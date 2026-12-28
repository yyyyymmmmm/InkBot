import Observation
import SwiftUI
import UIKit

// Keep existing window, deep link and restoration callers on the shared Settings destination type.
typealias MacSettingsSection = SettingsDestination

#if targetEnvironment(macCatalyst)

/// Native points. The detail column includes the grouped form's two outer gutters.
nonisolated struct MacSettingsColumns {
    let width: CGFloat
    let sidebar: CGFloat

    init(available: CGFloat) {
        let menu: CGFloat = 212
        let detail: CGFloat = 664
        let total = min(max(0, available), menu + detail)
        width = total
        sidebar = min(menu, total * 0.4, max(200, (total * 0.25).rounded()))
    }
}

/// Dedicated navigation stack for the Mac Settings modal (`MacPlaceTitle` and `MacWindow.pageBar`
/// recognize it so root titles lead cleanly and pushed sub-pages show `< Back  Subpage`).
final class MacSettingsNavigationController: UINavigationController {
    private var tokens: [NSObjectProtocol] = []
    private let solidSurface: UIColor
    private let isSidebar: Bool
    private var paneDelegate: MacSettingsPaneDelegate?

    init(solidSurface: UIColor = InkBotPalette.groupedPage, isSidebar: Bool = false) {
        self.solidSurface = solidSurface
        self.isSidebar = isSidebar
        super.init(nibName: nil, bundle: nil)
        if !isSidebar {
            let proxy = MacSettingsPaneDelegate()
            self.paneDelegate = proxy
            self.delegate = proxy
        }
    }

    init(rootViewController: UIViewController, solidSurface: UIColor, isSidebar: Bool = false) {
        self.solidSurface = solidSurface
        self.isSidebar = isSidebar
        super.init(rootViewController: rootViewController)
    }

    required init?(coder aDecoder: NSCoder) {
        self.solidSurface = InkBotPalette.groupedPage
        self.isSidebar = false
        super.init(coder: aDecoder)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationBar.prefersLargeTitles = false
        if isSidebar {
            setNavigationBarHidden(true, animated: false)
        } else if delegate == nil {
            delegate = PushedPageTitles.shared
        }
        // Always paint solid opaque surfaces inside the floating Settings modal sheet so grouped cards pop crisply.
        traitOverrides[MacGlassCanvasTrait.self] = false
        applyBarAppearance()
        for name in [Theme.didChange, MacGlassShell.transparencyDidChange] {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyBarAppearance() }
            })
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitAccessibilityContrast.self]) { (self: MacSettingsNavigationController, _) in
            self.applyBarAppearance()
        }
    }

    isolated deinit {
        for token in tokens { NotificationCenter.default.removeObserver(token) }
    }

    func applyBarAppearance() {
        traitOverrides[MacGlassCanvasTrait.self] = false
        view.isOpaque = true
        view.backgroundColor = solidSurface
        guard !isSidebar else { return }

        let dark = traitCollection.userInterfaceStyle == .dark
        let hairline = dark ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.08)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = solidSurface
        appearance.shadowColor = hairline
        appearance.titleTextAttributes = ThemeChrome.titleAttributes(MacType.pageTitle).merging([.foregroundColor: InkBotPalette.label]) { _, new in new }

        navigationBar.scrollEdgeAppearance = appearance
        navigationBar.compactScrollEdgeAppearance = appearance
        navigationBar.standardAppearance = appearance
        navigationBar.compactAppearance = appearance
        if let root = viewControllers.first {
            root.navigationItem.scrollEdgeAppearance = appearance
            root.navigationItem.compactScrollEdgeAppearance = appearance
            root.navigationItem.standardAppearance = appearance
            root.navigationItem.compactAppearance = appearance
        }
    }
}

/// Pushed pages keep their own toolbar actions. The close button lives in the fixed sidebar.
@MainActor
private final class MacSettingsPaneDelegate: NSObject, UINavigationControllerDelegate {
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        PushedPageTitles.shared.navigationController(navigationController, willShow: viewController, animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        PushedPageTitles.shared.navigationController(navigationController, didShow: viewController, animated: animated)
        if let nav = navigationController as? MacSettingsNavigationController {
            nav.applyBarAppearance()
        }
    }
}

@MainActor @Observable
final class MacSettingsState {
    static let lastSectionKey = "hqn.settings.lastMacSection"

    var selected: MacSettingsSection = {
        #if DEBUG
        if let key = UserDefaults.standard.string(forKey: "InkBotDebugSettingsSection"),
           let asked = MacSettingsSection(storageKey: key) {
            return asked
        }
        if let raw = UserDefaults.standard.string(forKey: "InkBotDebugSettingsCategory"),
           let cat = SettingsCategory(rawValue: raw) {
            return MacSettingsSection.defaultSection(for: cat)
        }
        #endif
        if let saved = UserDefaults.standard.string(forKey: MacSettingsState.lastSectionKey),
           let section = MacSettingsSection(storageKey: saved) {
            return section
        }
        return .appearance
    }()

    var moreRows: [MoreRow] = []

    func setSelected(_ section: MacSettingsSection, persist: Bool) {
        selected = section
        if persist {
            UserDefaults.standard.set(section.storageKey, forKey: Self.lastSectionKey)
        }
    }
}

/// Focused centered modal sheet for Mac Settings (Cursor / Notion / Raycast style): dims the live workspace behind
/// a crisp floating rounded two-pane card (Settings sidebar | active Settings detail stack), keeping chats, tabs, and
/// sidebar visibly anchored underneath. Clicking the dimmed backdrop, pressing `✕`, or hitting `Esc` closes straight
/// back into the workspace.
@MainActor
final class MacSettingsModalController: UIViewController {
    let sidebarNav: MacSettingsNavigationController
    let paneStack: MacSettingsNavigationController
    private let onDismiss: () -> Void

    let scrimView = UIView()
    let cardShadow = UIView()
    let cardView = UIView()
    private let divider = UIView()
    private var themeToken: NSObjectProtocol?
    private var lastShadowBounds: CGRect = .zero

    static let sidebarSurface = InkBotPalette.drawer

    init(sidebarNav: MacSettingsNavigationController, paneStack: MacSettingsNavigationController, onDismiss: @escaping () -> Void) {
        self.sidebarNav = sidebarNav
        self.paneStack = paneStack
        self.onDismiss = onDismiss
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        if let themeToken { NotificationCenter.default.removeObserver(themeToken) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.isOpaque = false
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "mac-settings.split"

        scrimView.autoresizingMask = []
        let tap = UITapGestureRecognizer(target: self, action: #selector(scrimTapped))
        scrimView.addGestureRecognizer(tap)
        scrimView.accessibilityIdentifier = "mac-settings.scrim"
        view.addSubview(scrimView)

        cardShadow.autoresizingMask = []
        cardShadow.backgroundColor = .clear
        cardShadow.layer.shadowColor = UIColor.black.cgColor
        view.addSubview(cardShadow)

        cardView.autoresizingMask = []
        cardView.clipsToBounds = true
        cardView.layer.cornerRadius = 22
        cardView.layer.cornerCurve = .continuous
        cardView.accessibilityIdentifier = "mac-settings.card"
        MacTitleBarClick.markInteractive(cardView)
        cardShadow.addSubview(cardView)

        addChild(sidebarNav)
        sidebarNav.view.autoresizingMask = []
        cardView.addSubview(sidebarNav.view)
        sidebarNav.didMove(toParent: self)

        addChild(paneStack)
        paneStack.view.autoresizingMask = []
        cardView.addSubview(paneStack.view)
        paneStack.didMove(toParent: self)

        divider.autoresizingMask = []
        divider.isUserInteractionEnabled = false
        cardView.addSubview(divider)

        themeToken = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restyleChrome()
                self?.viewIfLoaded?.setNeedsLayout()
            }
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self, UITraitDisplayScale.self]) { (vc: MacSettingsModalController, _) in
            vc.restyleChrome()
            vc.view.setNeedsLayout()
        }
        restyleChrome()
    }

    @objc private func scrimTapped() {
        onDismiss()
    }

    private func restyleChrome() {
        let dark = traitCollection.userInterfaceStyle == .dark
        scrimView.backgroundColor = UIColor(white: 0, alpha: dark ? 0.44 : 0.24)
        cardView.backgroundColor = InkBotPalette.groupedPage
        cardView.layer.borderWidth = InkBotShape.pixel(traitCollection.displayScale)
        cardView.layer.borderColor = (dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.12)).resolvedColor(with: traitCollection).cgColor
        cardShadow.layer.shadowOffset = CGSize(width: 0, height: dark ? 18 : 14)
        cardShadow.layer.shadowRadius = dark ? 44 : 36
        cardShadow.layer.shadowOpacity = dark ? 0.56 : 0.22
        divider.backgroundColor = dark ? UIColor(white: 1, alpha: 0.08) : UIColor(white: 0, alpha: 0.08)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        if scrimView.frame != bounds { scrimView.frame = bounds }

        let padH: CGFloat = bounds.width < 760 ? 16 : 32
        let topSafe = max(MacGlassShell.topBarHeight + 8, 44)
        let padBottom: CGFloat = 24
        let availW = max(1, bounds.width - padH * 2)
        let availH = max(1, bounds.height - topSafe - padBottom)
        let columns = MacSettingsColumns(available: availW)
        let cardW = columns.width
        let cardH = min(740, availH)
        let cardX = ((bounds.width - cardW) / 2).rounded()
        let centeredY = ((bounds.height - cardH) / 2).rounded()
        let cardY = max(topSafe, min(centeredY, bounds.height - padBottom - cardH))
        let cardFrame = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
        let cardBounds = CGRect(origin: .zero, size: cardFrame.size)

        if cardShadow.bounds.size != cardBounds.size { cardShadow.bounds = cardBounds }
        let cardCenter = CGPoint(x: cardFrame.midX, y: cardFrame.midY)
        if cardShadow.center != cardCenter { cardShadow.center = cardCenter }
        if cardView.frame != cardBounds { cardView.frame = cardBounds }
        if lastShadowBounds != cardBounds {
            lastShadowBounds = cardBounds
            cardShadow.layer.shadowPath = UIBezierPath(roundedRect: cardBounds, cornerRadius: cardView.layer.cornerRadius).cgPath
        }

        let pixel = InkBotShape.pixel(traitCollection.displayScale)
        let sidebarWidth = columns.sidebar
        let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let (menuRect, rest) = cardBounds.divided(atDistance: min(sidebarWidth, cardBounds.width), from: rtl ? .maxXEdge : .minXEdge)
        let dividerRect = CGRect(x: rtl ? menuRect.minX - pixel : menuRect.maxX, y: 0, width: pixel, height: cardBounds.height)
        var detailRect = rest
        if rtl {
            detailRect.size.width = max(0, detailRect.size.width - pixel)
        } else {
            detailRect.origin.x += pixel
            detailRect.size.width = max(0, detailRect.size.width - pixel)
        }
        if sidebarNav.view.frame != menuRect { sidebarNav.view.frame = menuRect }
        if divider.frame != dividerRect { divider.frame = dividerRect }
        if paneStack.view.frame != detailRect { paneStack.view.frame = detailRect }
    }
}

/// Coordinates focused centered-modal Mac Settings inside `RootSplitController`: keeps the live workspace visible
/// behind a dimmed scrim and presents the grouped Settings sidebar + active detail pane inside `modalController`.
@MainActor
final class MacSettingsController {
    let model: SettingsRootModel
    let router: SettingsRouter
    let actions: SettingsFileActions
    let state = MacSettingsState()
    let paneStack: MacSettingsNavigationController
    let sidebarNav: MacSettingsNavigationController
    let sidebarController: UIViewController
    let modalController: MacSettingsModalController
    var onClose: (() -> Void)?

    private var timer: Timer?
    private var activeConfigSectionID: String?
    private weak var activeConfigStore: GatewayConfigStore?
    private var pendingInitialSection: MacSettingsSection?
    private var pendingRootOverride: ((SettingsRouter) -> UIViewController)?
    private var didMountInitialPage = false

    init(
        services: any AppServices,
        initialSection: MacSettingsSection? = nil,
        rootOverride: ((SettingsRouter) -> UIViewController)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose
        self.pendingInitialSection = initialSection
        self.pendingRootOverride = rootOverride
        self.router = SettingsRouter(services: services, navigation: nil)
        self.model = SettingsRootModel(services: services)
        self.actions = SettingsFileActions(router: router)
        self.model.ownWindow = true
        self.model.twoColumn = true

        let state = self.state
        var selectHandler: ((MacSettingsSection) -> Void)?
        var resultHandler: ((SettingsSearchEntry.Target) -> Void)?
        var closeHandler: (() -> Void)?

        let paneStack = MacSettingsNavigationController(solidSurface: InkBotPalette.groupedPage, isSidebar: false)
        self.paneStack = paneStack

        let sidebarView = MacSettingsSidebarView(
            model: model,
            state: state,
            onClose: { closeHandler?() },
            onSelect: { selectHandler?($0) },
            onOpenResult: { resultHandler?($0) }
        )
        let host = UIHostingController(rootView: InkBotScaledRoot(sidebarView))
        host.title = nil
        host.navigationItem.largeTitleDisplayMode = .never
        host.view.isOpaque = false
        host.view.backgroundColor = .clear
        host.view.accessibilityIdentifier = "mac-settings.sidebar"
        self.sidebarController = host

        let nav = MacSettingsNavigationController(rootViewController: host, solidSurface: MacSettingsModalController.sidebarSurface, isSidebar: true)
        self.sidebarNav = nav

        self.modalController = MacSettingsModalController(sidebarNav: nav, paneStack: paneStack) {
            closeHandler?()
        }

        router.navigation = paneStack
        router.jump = { [weak self] category in
            // No-op when the user is already inside a section of `category` (e.g. clicking Advanced › Subagents
            // or Voice › Text to Speech stays on Advanced / Voice instead of re-rooting on Models).
            guard let self, self.state.selected.legacyCategory != category else { return }
            self.select(MacSettingsSection.defaultSection(for: category))
        }
        router.openGateway = { [weak self] in
            self?.model.query = ""
            self?.select(.gateway)
        }
        router.selectRoot = { [weak self] id in
            self?.handleOpenRoot(id) ?? false
        }
        router.selectConfigSection = { [weak self] section, reveal in
            self?.handleOpenConfigSection(section, reveal: reveal) ?? false
        }
        actions.onStatus = { [weak model] in model?.fileStatus = $0 }
        actions.onResetting = { [weak model] in model?.resetting = $0 }
        model.openResult = { [weak self] target in
            self?.open(target: target)
        }

        selectHandler = { [weak self] section in self?.select(section) }
        resultHandler = { [weak self] target in self?.open(target: target) }
        closeHandler = { [weak self] in self?.onClose?() }

        refreshMoreRows()
    }

    /// Mounts the starting Settings page once `containerController` is already inside `macCanvas` at its final
    /// bounds so `MacPlaceTitle`, `MacWindow.pageBar`, safe-area insets, and SwiftUI's `List` settle on frame 0.
    func mountInitialPage() {
        guard !didMountInitialPage else { return }
        didMountInitialPage = true
        sidebarNav.applyBarAppearance()
        let startSection = pendingInitialSection ?? initialAvailableSection()
        let override = pendingRootOverride
        pendingInitialSection = nil
        pendingRootOverride = nil
        if let override, isAvailable(startSection) {
            select(startSection, customRoot: override(router))
        } else {
            select(startSection)
        }
    }

    func start() {
        mountInitialPage()
        model.refresh()
        model.start()
        refreshMoreRows()
        Task { [model] in await model.refreshNotifications() }
        if let store = model.configStore { Task { await store.load() } }
        timer?.invalidate()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AppVisibility.shared.isVisible else { return }
                self.model.refresh()
                self.refreshMoreRows()
            }
        }
        t.tolerance = 1.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Replaces the root controller of `paneStack` directly (used by deep links such as Add Provider… so the
    /// Providers page opens in place instead of pushing a second Providers page on top of itself).
    func replaceRoot(_ controller: UIViewController) {
        controller.navigationItem.largeTitleDisplayMode = .never
        paneStack.setViewControllers([controller], animated: false)
        MacWindow.pageBar(controller)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        model.stop()
        flushActiveConfigIfNeeded()
    }

    func focusSearch() {
        model.focusSearch += 1
    }

    func backOrClose() {
        if let presented = paneStack.presentedViewController {
            presented.dismiss(animated: true)
            return
        }
        if paneStack.viewControllers.count > 1 {
            paneStack.popViewController(animated: true)
            return
        }
        if !model.query.isEmpty {
            model.query = ""
            return
        }
        onClose?()
    }

    func refreshMoreRows() {
        var next = SettingsRootView.movedFromMore()
        next.append(MoreRow(id: "mac-general", title: String(localized: "General"),
                            symbol: "gearshape", tile: InkBotPalette.tintText, make: { [weak self] in
            self?.generalPage()
        }))
        next.append(MoreRow(id: "usage", title: String(localized: "Subscriptions & Usage"),
                            symbol: "chart.bar", tile: InkBotPalette.tintText, make: { [weak self] in
            guard let self else { return nil }
            if let usage = MacSettingsUsage.make(services: self.model.services, router: self.router) { return usage }
            return SettingsPageController(title: String(localized: "Subscriptions & Usage"),
                ContentUnavailableView {
                    Label("Quota unavailable", systemImage: "chart.bar")
                } actions: {
                    Button("Try Again") { [weak self] in self?.select(.more("usage")) }
                })
        }))
        next.append(MoreRow(id: "keyboard-shortcuts", title: String(localized: "Shortcuts"),
                            symbol: "keyboard", tile: InkBotPalette.tintText, make: { KeyShortcutsSheet.settingsPage() }))
        if next.map(\.id) != state.moreRows.map(\.id) {
            state.moreRows = next
        }
    }

    private func initialAvailableSection() -> MacSettingsSection {
        let wanted = state.selected
        if isAvailable(wanted) { return wanted }
        return .appearance
    }

    private func isAvailable(_ section: MacSettingsSection) -> Bool {
        SettingsDirectory(services: model.services, moreRows: state.moreRows).contains(section)
    }

    private func flushActiveConfigIfNeeded() {
        if activeConfigSectionID != nil {
            (activeConfigStore ?? model.configStore)?.flush()
            activeConfigSectionID = nil
            activeConfigStore = nil
        }
    }

    /// Selects a top-level sidebar destination and sets its page directly as `paneStack`'s root (zero middle-menu drill-down).
    func select(_ section: MacSettingsSection, reveal: String? = nil, customRoot: UIViewController? = nil) {
        let directory = SettingsDirectory(services: model.services, moreRows: state.moreRows)
        let available = directory.contains(section)
        let resolved: MacSettingsSection = !available ? .appearance :
            (section == .sounds ? .notifications : section)
        let owner = directory.owner(of: resolved)
        flushActiveConfigIfNeeded()
        state.setSelected(resolved, persist: available)
        model.gatewayMarked = (owner == .gateway)
        if case .config(let id) = resolved, let sec = ConfigCatalog.section(id), ConfigScreens.flattensOnMac(sec) {
            activeConfigSectionID = id
            activeConfigStore = model.configStore
        }
        let vc = (available ? customRoot : nil) ?? makeRootController(for: resolved, reveal: reveal)
        vc.navigationItem.largeTitleDisplayMode = .never
        vc.navigationItem.backButtonTitle = nil
        var stack = [vc]
        if owner != resolved {
            let parent = makeRootController(for: owner, reveal: nil)
            parent.navigationItem.largeTitleDisplayMode = .never
            stack.insert(parent, at: 0)
        }
        if !MacSettingsHome.sections.contains(owner) {
            stack.insert(generalPage(), at: 0)
        }
        paneStack.setViewControllers(stack, animated: false)
        MacWindow.pageBar(vc)
    }

    /// Handles a search hit from the sidebar or Open Quickly (⌘K).
    func open(target: SettingsSearchEntry.Target) {
        model.query = ""
        switch target {
        case .root(let id):
            if id.hasPrefix("row:") {
                reveal(id)
                return
            }
            if id == "sound-picker" {
                select(.sounds, reveal: model.completionSound ? SoundsHapticsRows.sound : SoundsHapticsRows.completionSound)
                return
            }
            if id == "attachment-limit" {
                if model.configStore != nil, let chat = ConfigCatalog.section("chat") {
                    select(.config(chat.id))
                } else {
                    select(.chat, reveal: ChatSettingsRows.attachmentLimit)
                }
                return
            }
            if id == SettingsSearch.statusTarget {
                select(.gateway)
                if let make = SettingsHooks.commandCenter?() {
                    let page = make()
                    page.navigationItem.largeTitleDisplayMode = .never
                    paneStack.pushViewController(page, animated: true)
                }
                return
            }
            SettingsNavigator.openRoot(id, router: router)
        case .page(let key):
            guard let page = ConfigCatalog.page(key) else { return }
            select(.config(page.section))
            if let section = ConfigCatalog.section(page.section), !ConfigScreens.flattensOnMac(section),
               let controller = ConfigScreens.makePage(page, router: router) {
                router.push(controller)
            }
        case .field(let pageKey, let key):
            guard let page = ConfigCatalog.page(pageKey) else { return }
            if let section = ConfigCatalog.section(page.section), ConfigScreens.flattensOnMac(section) {
                ConfigFieldReveal.shared.pending = key
                select(.config(page.section))
            } else {
                select(.config(page.section))
                if pageKey == "advanced.delegation" || !ConfigCatalog.customPages.contains(pageKey) {
                    ConfigFieldReveal.shared.pending = key
                }
                if let controller = ConfigScreens.makePage(page, router: router) {
                    router.push(controller)
                }
            }
        case .action(let id):
            switch id {
            case "export":
                select(.backup)
                actions.export()
            case "import":
                select(.backup)
                actions.pickImport()
            case "clear-models":
                select(.chat)
                actions.confirmClearModels()
            default:
                select(.backup)
                actions.confirmReset()
            }
        }
    }

    func reveal(_ rowID: String) {
        model.query = ""
        if rowID == "row:inkbot-deployment", handleOpenRoot(rowID) { return }
        if rowID == "row:tasks" {
            select(.config("workspace"), reveal: rowID)
            return
        }
        if let section = MacSettingsSection.section(forRowID: rowID) {
            select(section, reveal: rowID)
        }
    }

    /// Intercepts `SettingsNavigator.openRoot` so top-level destinations replace the pane root directly
    /// and sub-pages first select their owning section and push ONLY the child (no duplicate parent).
    private func handleOpenRoot(_ id: String) -> Bool {
        // Direct top-level sidebar destinations become the pane root with no `< Back`.
        if let direct = directSection(forRootID: id) {
            select(direct)
            return true
        }
        if id == "about:perf-log" || id == "about:detailed-log" {
            select(.help, reveal: "about." + id.dropFirst("about:".count))
            return true
        }
        // Sub-pages whose `SettingsNavigator` case pushes `[parent, child]` on iOS: here `select(parent)` is already
        // the root of `paneStack`, so push only `child` directly.
        let services = model.services
        switch id {
        case "phone-calls":
            select(.config("voice"))
            if let client = (services as? AppModel)?.client {
                router.push("Phone Calls (Beta)", PhoneSettingsView(accountID: client.account.id))
            }
            return true
        case ComposioRow.id:
            select(.capabilities)
            router.push(ConnectAppsScreens.makeRoot(services: services))
            return true
        case "row:inkbot-deployment" where CapabilitiesHubView.canUpdatePlugins(services as? AppModel):
            select(.capabilities)
            router.push(CapabilitiesPages.deployment(router: router, settingsPage: true))
            return true
        case "skills", "connectors", "tools", "plugins":
            select(.capabilities)
            if let tab = CapabilitiesTab(rawValue: id) {
                let pages = CapabilitiesPages.pages(tab, services: services, settingsPage: true)
                if let child = pages.last, pages.count > 1 { router.push(child) } else if let first = pages.first { router.push(first) }
            }
            return true
        case "browser-use-cloud":
            select(.config("browser"))
            let cloud = SettingsPageController(title: String(localized: "Browser Use Cloud"), BrowserCloudSettingsView(model: BrowserCloudSettingsModel(
                service: (services as? AppModel)?.browser, router: router)))
            router.push(cloud)
            return true
        case "sessions":
            select(.config("workspace"))
            if let store = model.configStore {
                router.push(SettingsSearch.sessionsPageTitle, SessionsSettingsView(store: store, router: router))
            }
            return true
        case "auxiliary-models":
            select(.config("model"))
            if let page = ConfigCatalog.page("model.auxiliary"), let aux = ConfigScreens.makePage(page, router: router) {
                router.push(aux)
            } else {
                router.push("Auxiliary Models", AuxiliaryModelsView(router: router))
            }
            return true
        case SettingsSearch.statusTarget:
            select(.gateway)
            if let open = SettingsHooks.commandCenter?() { router.push(open()) }
            return true
        case "licenses":
            select(.about)
            router.push("Open-Source Licenses", LicensesView(router: router))
            return true
        default:
            break
        }
        // Single-page sub-pages (`theme`, `chat-bubbles`, `backgrounds`, `tab-order`, `app-icon`, `tool-calls`, `diagnostics`):
        // switch to the parent section root first, then let `SettingsNavigator.openRoot` push the sub-page.
        if let parent = MacSettingsSection.section(forRootID: id) {
            select(parent)
        }
        return false
    }

    private func handleOpenConfigSection(_ section: ConfigSection, reveal: String?) -> Bool {
        select(.config(section.id), reveal: reveal)
        return true
    }

    private func directSection(forRootID id: String) -> MacSettingsSection? {
        SettingsDestination(storageKey: id)
    }

    private func generalPage() -> UIViewController {
        let page = SettingsPageController(title: String(localized: "General"),
            MacSettingsHome(model: model, state: state) { [weak self] item in self?.select(item) })
        page.navigationItem.largeTitleDisplayMode = .never
        page.navigationItem.backButtonTitle = String(localized: "General")
        page.view.accessibilityIdentifier = "settings.general"
        return page
    }

    private func makeRootController(for section: MacSettingsSection, reveal: String?) -> UIViewController {
        switch section {
        case .gateway:
            return GatewayPageController(services: model.services, router: router)
        case .appearance:
            return AppearancePage.make(model: model, router: router, reveal: reveal)
        case .chat:
            return ChatSettingsPage.make(model: model, router: router, actions: actions, reveal: reveal)
        case .notifications:
            return NotificationsSettingsController(app: model.services as? AppModel, reveal: reveal)
        case .sounds:
            return SoundsHapticsPage.make(model: model, router: router, reveal: reveal)
        case .deviceLock: // The phone-only destination is excluded from the Mac directory.
            return AppearancePage.make(model: model, router: router, reveal: nil)
        case .deviceAccess:
            return DeviceAccessSettingsController()
        case .config(let id):
            if id == "voice" { return VoiceSettingsScreens.makeSection(router: router) }
            if let sec = ConfigCatalog.section(id), let store = model.configStore {
                return SettingsPageController(
                    title: ConfigScreens.displayTitle(for: sec, services: model.services),
                    ConfigSectionView(section: sec, store: store, router: router, reveal: reveal)
                )
            }
            return AppearancePage.make(model: model, router: router)
        case .capabilities:
            return CapabilitiesHubController(services: model.services, settingsPage: true, reveal: reveal)
        case .services:
            return ServicesSettingsPage.make(router: router)
        case .passwords:
            return PasswordsPageController(router: router)
        case .shopping:
            return ShoppingPaymentsPageController(router: router)
        case .providers:
            return SettingsPageController(title: String(localized: "Providers"), ProvidersPageView(router: router))
        case .keys:
            return SettingsPageController(title: String(localized: "Keys"), KeysPageView(router: router))
        case .billing:
            return SettingsPageController(title: String(localized: "Billing"), BillingPageView(router: router))
        case .more(let id):
            if let row = state.moreRows.first(where: { $0.id == id }), let vc = row.make() {
                return vc
            }
            return AppearancePage.make(model: model, router: router)
        case .backup:
            return BackupResetPage.make(model: model, actions: actions)
        case .help:
            return SettingsPageController(title: String(localized: "Help Center"), InkBotHelpView(services: model.services, router: router, reveal: reveal))
        case .feedback:
            return SettingsPageController(title: String(localized: "Feedback"), InkBotFeedbackView())
        case .about:
            return AboutController(services: model.services, router: router)
        }
    }
}

/// Keep the workspace navigation short, with every existing destination still available
/// through General, search and deep links.
private struct MacSettingsHome: View {
    static let sections: [MacSettingsSection] = [.appearance, .more("mac-general"), .more("usage"), .more("keyboard-shortcuts")]
    @Bindable var model: SettingsRootModel
    @Bindable var state: MacSettingsState
    let onSelect: (MacSettingsSection) -> Void

    var body: some View {
        let directory = SettingsDirectory(services: model.services, moreRows: state.moreRows)
        InkBotSettingsList {
            ForEach(directory.groups) { group in
                let isPreferences = group.items.contains(.appearance)
                Section {
                    if isPreferences {
                        if model.configStore != nil {
                            Toggle(isOn: Binding(get: { model.resumeLastSession }, set: { model.setResumeLastSession($0) })) {
                                SettingsRowLabel(title: String(localized: "Resume Last Chat"), systemImage: "arrow.counterclockwise")
                            }
                        }
                        NavRow(title: String(localized: "Gateway"), systemImage: "server.rack", value: model.gatewayName) {
                            onSelect(.gateway)
                        }
                        .accessibilityHint(model.statusLine)
                        .accessibilityIdentifier("settings.gateway-card")
                    }
                    ForEach(group.items.filter { !Self.sections.contains($0) }) { item in
                        let issue = item == .capabilities ? CapabilitiesIssues.moreStatus()?.text : nil
                        NavRow(title: item.title(services: model.services, moreRows: state.moreRows),
                               systemImage: item.symbol(moreRows: state.moreRows), value: issue, valueIsIssue: issue != nil) {
                            onSelect(item)
                        }
                        .accessibilityIdentifier("settings.nav." + item.storageKey)
                    }
                } header: {
                    if !isPreferences { InkBotSectionLabel { Text(group.title) } }
                }
            }
            SettingsDocumentLinks { model.openResult?($0) }
        }
    }
}

/// Account selection remains scoped to the chat (or the default agent), while
/// history always describes the gateway. Neither opens a second Settings window.
private struct MacSettingsUsage: View {
    let subscriptions: SubscriptionStore
    let history: UsagePageModel
    let router: SettingsRouter

    static func make(services: any AppServices, router: SettingsRouter) -> UIViewController? {
        guard let client = (services as? any GatewaySettingsServices)?.settingsAPI?.client,
              client.account.id == services.account?.id else { return nil }
        let store: SubscriptionStore
        if let tabs = MainTabController.current, tabs.services.account?.id == client.account.id,
           let scoped = SidebarUsagePanel.subscriptions(in: tabs), scoped.gateway === client {
            store = scoped
        } else {
            store = SubscriptionStore(services: services, profile: InkBotHeader.currentBot(in: services)?.id)
        }
        let history = UsagePage.history(client: client)
        let page = SettingsPageController(title: String(localized: "Subscriptions & Usage"),
                                          Self(subscriptions: store, history: history, router: router))
        page.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .refresh, primaryAction: UIAction { _ in
            guard !store.switching, !store.refreshing, !history.busy, store.gateway === client else { return }
            Task { await store.refresh() }
            Task { await history.read() }
        })
        page.onDisappear = { store.stop() }
        return page
    }

    var body: some View {
        InkBotSettingsList {
            Section {
                SubscriptionStatus(store: subscriptions)
                if subscriptions.accounts.isEmpty && subscriptions.errorText == nil {
                    if subscriptions.refreshing {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Quota unavailable").foregroundStyle(Color.inkBotLabel2)
                    }
                }
                ForEach(subscriptions.accounts) { account in
                    accountRow(account)
                }
            } header: {
                InkBotSectionLabel { Text("Subscription quota") }
            }

            if case .failed(let reason) = history.load {
                Section {
                    MoreErrorState(title: String(localized: "Couldn’t Load \(CommandCenterNames.usage)"),
                                   reason: reason) { history.retry() }
                }
            } else {
                UsageSections(model: history, showProgress: true, embedded: true)
            }
        }
        .accessibilityIdentifier("settings.usage")
        .onAppear { subscriptions.start(); history.appear() }
        .task { await subscriptions.opened() }
    }

    private func accountRow(_ account: SubscriptionAccount) -> some View {
        Button {
            let detail = SubscriptionDetail(store: subscriptions, accountID: account.id) {
                [weak nav = router.navigation, weak origin = router.navigation?.topViewController] in
                guard let nav, let origin, nav.viewControllers.dropLast().last === origin else { return }
                nav.popViewController(animated: !InkBotMotion.reduced)
            }
            let page = SettingsPageController(title: String(localized: "Subscription details"), detail)
            page.view.accessibilityIdentifier = "settings.subscription-detail"
            router.push(page)
        } label: {
            MacSubscriptionRow(store: subscriptions, account: account)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(account.isCurrent ? .isSelected : [])
        .accessibilityIdentifier("settings.subscription")
    }
}

// MARK: - Sidebar View

/// In-canvas Settings navigation menu (mounted as the leading column inside `macCanvas` beside the active
/// Settings page, leaving the far-left `MacSidebar` completely untouched).
/// The leading column uses the same palette and selection treatment as the workspace.
private struct MacSettingsSidebarView: View {
    @Bindable var model: SettingsRootModel
    @Bindable var state: MacSettingsState
    let onClose: () -> Void
    let onSelect: (MacSettingsSection) -> Void
    let onOpenResult: (SettingsSearchEntry.Target) -> Void

    @FocusState private var searching: Bool
    @Environment(\.colorScheme) private var scheme

    private static var selectionFill: Color { Color(uiColor: MacSelection.accent) }
    private static var selectionRadius: CGFloat { MacSelection.radius }
    private static var titleFont: UIFont { MacSidebar.font(22, weight: .bold) }

    private var isSearching: Bool { !model.query.trimmingCharacters(in: .whitespaces).isEmpty }

    private var subtitleInk: Color { Color.inkBotLabel.opacity(scheme == .dark ? 0.72 : 0.66) }
    private var rowMinHeight: CGFloat { MacCanvas.sidebarRowHeight }

    var body: some View {
        let _ = Theme.touch()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: dp(8)) {
                Text("Settings")
                    .font(Font(Self.titleFont))
                    .tracking(ThemeChrome.titleAttributes(Self.titleFont)[.kern] as? CGFloat ?? 0)
                    .foregroundStyle(Color.inkBotLabel)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(Font(MacSidebar.font(14, weight: .medium)))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(width: MacCanvas.chromeButtonSize, height: MacCanvas.chromeButtonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Close Settings"))
                .accessibilityIdentifier("mac-settings.close")
                .help(Text("Close Settings (Esc)"))
            }
            .padding(.horizontal, MacSidebar.inset + dp(2))
            .padding(.top, dp(20))
            .padding(.bottom, dp(10))
            searchField
                .padding(.horizontal, MacSidebar.inset)
                .padding(.bottom, dp(12))
            ScrollView {
                VStack(alignment: .leading, spacing: dp(4)) {
                    if isSearching {
                        searchResultsList
                    } else {
                        groupedNavigation
                    }
                }
                .padding(.horizontal, MacSidebar.inset)
                .padding(.bottom, dp(16))
            }
            .scrollIndicators(.hidden)
        }
        .background(Color.clear)
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: dp(8)) {
            Image(systemName: "magnifyingglass")
                .font(Font(MacSidebar.font(16, weight: .medium)))
                .foregroundStyle(Color.inkBotLabel.opacity(scheme == .dark ? 0.76 : 0.66))
            TextField(
                "",
                text: $model.query,
                prompt: Text("Search Settings").foregroundStyle(Color.inkBotLabel.opacity(scheme == .dark ? 0.60 : 0.54))
            )
                .textFieldStyle(.plain)
                .font(Font(MacSidebar.font(MacSidebar.scheme.search)))
                .foregroundStyle(Color.inkBotLabel)
                .frame(maxWidth: .infinity)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("settings.search")
                .focused($searching)
                .onChange(of: model.focusSearch) { _, _ in searching = true }
                .onSubmit {
                    guard let first = model.searchResults.first else { return }
                    searching = false
                    onOpenResult(first.target)
                }
                .onKeyPress(.escape) {
                    if !model.query.isEmpty {
                        model.query = ""
                        return .handled
                    }
                    searching = false
                    return .handled
                }
            if !model.query.isEmpty {
                Button { model.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Font(MacSidebar.font(16)))
                        .foregroundStyle(Color.inkBotLabel.opacity(scheme == .dark ? 0.72 : 0.62))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear Search")
            }
        }
        .padding(.horizontal, dp(12))
        .frame(minHeight: (36 * MacSidebar.chrome).rounded())
        .background {
            RoundedRectangle(cornerRadius: dp(10), style: .continuous).fill(Color.inkBotLabel.opacity(scheme == .dark ? 0.10 : 0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: dp(10), style: .continuous).strokeBorder(Color.inkBotStroke, lineWidth: InkBotShape.hairline)
        }
    }

    private var groupedNavigation: some View {
        let available = SettingsDirectory(services: model.services, moreRows: state.moreRows)
        return ForEach(MacSettingsHome.sections.filter { available.contains($0) }) { item in
            navRow(item)
        }
    }

    private func navRow(_ item: MacSettingsSection) -> some View {
        let owner = SettingsDirectory(services: model.services, moreRows: state.moreRows).owner(of: state.selected)
        let on = item == (MacSettingsHome.sections.contains(owner) ? owner : .more("mac-general"))
        let title = item.title(services: model.services, moreRows: state.moreRows)
        let symbol = item.symbol(moreRows: state.moreRows)
        let general = item == .more("mac-general")
        return Button { onSelect(item) } label: {
            HStack(spacing: dp(10)) {
                sidebarIcon(symbol: symbol, selected: on)
                Text(title)
                    // [mac-polish-1209] Regular at rest, medium when chosen (was medium/semibold): one step, as the main sidebar.
                    .font(Font(MacSidebar.font(MacSidebar.placeSize, weight: on ? .medium : .regular)))
                    .foregroundStyle(on ? Color.inkBotTintText : Color.inkBotLabel)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .truncationMode(.tail)
                    .padding(.vertical, InkBotSpacing.titleGap)
                Spacer(minLength: 4)
                if general, let capIssue = CapabilitiesIssues.moreStatus() {
                    Text(capIssue.text)
                        .font(Font(MacSidebar.font(14.5, weight: .semibold)))
                        .foregroundStyle(Color.inkBotRed)
                        .padding(.horizontal, dp(8))
                        .padding(.vertical, dp(2))
                        .background(Color.inkBotRed.opacity(0.18), in: Capsule())
                } else if general, PluginUpdateReminder.shared.hubValue != nil {
                    CountBadgeView(count: PluginUpdateReminder.shared.count)
                }
            }
            .padding(.horizontal, MacSidebar.iconLeading)
            .frame(minHeight: rowMinHeight)
            .modifier(MacSettingsRowMark(on: on, fill: Self.selectionFill, radius: Self.selectionRadius))
            .inkBotPointerFill(Self.selectionRadius, on: !on)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .help(title)
        .accessibilityIdentifier("settings.nav.\(item.storageKey)")
    }

    private func sidebarIcon(symbol: String, selected: Bool) -> some View {
        Image(systemName: SettingsRowLabel.outline(symbol, dark: scheme == .dark))
            .symbolRenderingMode(.monochrome)
            .font(Font(MacSidebar.font(MacSidebar.scheme.icon, weight: .regular)))
            .foregroundStyle(selected ? Color.inkBotTintText : Color.inkBotLabel2)
            .frame(width: MacSidebar.iconColumn, height: min(MacSidebar.iconColumn, rowMinHeight))
    }

    // MARK: In-Sidebar Live Search Results

    @ViewBuilder
    private var searchResultsList: some View {
        let results = model.searchResults
        if results.isEmpty {
            VStack(spacing: dp(8)) {
                Image(systemName: "magnifyingglass")
                    .font(Font(MacSidebar.font(22)))
                    .foregroundStyle(Color.inkBotLabel2)
                Text("No Matching Settings")
                    .font(Font(MacSidebar.font(MacSidebar.scheme.search, weight: .medium)))
                    .foregroundStyle(Color.inkBotLabel2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, dp(32))
            .accessibilityIdentifier("settings.search-empty")
        } else {
            ForEach(results) { result in
                Button {
                    searching = false
                    onOpenResult(result.target)
                } label: {
                    VStack(alignment: .leading, spacing: dp(2)) {
                        if !result.context.isEmpty {
                            Text(result.context)
                                .font(Font(MacSidebar.font(MacSidebar.scheme.heading, weight: .medium)))
                                .foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(1)
                        }
                        Text(result.label)
                            .font(Font(MacSidebar.font(MacSidebar.placeSize, weight: .regular)))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MacSidebar.iconLeading)
                    .padding(.vertical, dp(8))
                    .inkBotPointerFill(Self.selectionRadius)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help([result.context, result.label].filter { !$0.isEmpty }.joined(separator: " · "))
                .accessibilityIdentifier("settings.result.\(result.id)")
            }
        }
    }
}
/// Clear high-contrast active row pill inside the Settings modal sidebar so the active category reads immediately in
/// both Light and Dark mode, respecting Native Look (tinted pill) and Hermes Look (crisp elevated surface).
private struct MacSettingsRowMark: ViewModifier {
    let on: Bool
    let fill: Color
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        if on {
            if Theme.isDesktop {
                content
                    .background(dark ? Color.white.opacity(0.12) : Color.white, in: shape)
                    .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08), lineWidth: InkBotShape.hairline))
            } else {
                content
                    .background(Color.inkBotTint.opacity(dark ? 0.22 : 0.13), in: shape)
            }
        } else {
            content.background(Color.clear, in: shape)
        }
    }
}
#endif
