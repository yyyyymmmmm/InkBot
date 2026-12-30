// Browse, preview and pin files, images and links.

import QuickLookThumbnailing
import SwiftUI
import UIKit

final class ArtifactsViewController: UIViewController, UICollectionViewDelegate, UISearchResultsUpdating, PaneListEmptiness,
                                     UICollectionViewDragDelegate, UIGestureRecognizerDelegate {
    private nonisolated enum Section: Hashable { case filter, library, libraryRecent, images, showAllImages, day(String), more, state, count }
    private nonisolated enum Item: Hashable {
        case filter, image(String), showAllImages(Int), row(String), loadMore
        case state, skeleton(Int), count(String)
    }

    let store: ArtifactsStore
    let scope: PagesScope
    weak var services: PagesServices?
    private var isCurrentLibrary: Bool { services?.account?.id == store.account.id && services?.gateway === store.client }
    let makeChat: (any ChatSessionModel) -> UIViewController
    private let previews: ArtifactPreviews
    /// [mac-tools] Owner 2026-11-09 (the Tools sketch): on the Mac, Artifacts is a grid over the whole window,
    /// not rows in a list's column beside an empty pane: files and links are cards, as many across as fit, pictures a
    /// grid of thumbnails, and All · Images · Files · Links stand in the top bar. A file opened from it shows beside
    /// the grid (which narrows to one column of cards) and closes with its ✕. Bot Info's one-bot list keeps its rows.
    let isGrid: Bool
    /// Enabled only by the fourth root. Bot Info and secondary instances
    /// retain their existing presentation, data sources, permissions and source chat routes.
    var isInkBotLibrary = false {
        didSet {
            if isInkBotLibrary { title = String(localized: "Work Library") }
            if isViewLoaded {
                installLibraryPageHeader()
                view.setNeedsLayout()
            }
        }
    }
    private var isPhoneLibrary: Bool { isInkBotLibrary && UIDevice.current.userInterfaceIdiom == .phone }
    private var selectionPan: UIPanGestureRecognizer?
    func reservesLayoutSwipe(_ pan: UIPanGestureRecognizer) -> Bool {
        guard isPhoneLibrary, selecting, let collectionView,
              !collectionView.hasActiveDrag, !collectionView.hasActiveDrop,
              collectionView.numberOfSections > 0 else { return false }
        let point = pan.location(in: collectionView)
        let delta = pan.translation(in: collectionView)
        let origin = CGPoint(x: point.x - delta.x, y: point.y - delta.y)
        return selectionID(at: origin) != nil
    }

    private var libraryHeader: InkBotHeader?
    /// Fixed categories below the shared phone search field, or the selection toolbar.
    private let libraryPageHeader = UIView()
    private let librarySegments = InkBotListSegments(frame: .zero)
    private let layoutButton = UIButton(type: .system)
    private let selectionTop = UIStackView()
    private let selectAllButton = UIButton(type: .system)
    private let selectionCount = UILabel()
    private let selectionBottom = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let batchButtons = UIStackView()
    private let shareButton = UIButton(type: .system)
    private let draftButton = UIButton(type: .system)
    private var hidTabBar = false
    private var sharing: Task<Void, Never>?
    private var sweep: (baseline: ArtifactLibrarySelection, anchor: String)?
    private var libraryPageHeaderInstalled = false
    private var pageBackdrop: PageBackdrop?
    // The main library has a device-local layout preference.
    private static let libraryGridKey = "inkbot.library.grid"
    private var libraryCards = UserDefaults.standard.bool(forKey: ArtifactsViewController.libraryGridKey)
    private enum Category: String, CaseIterable {
        case all, images, files, links, other
        case documents, sheets, slides, audio, otherFiles

        static let phoneTabs: [Self] = [.all, .images, .files, .other]
        static let tabs: [Self] = [.all, .images, .files, .links, .other]

        var tab: Self {
            switch self {
            case .documents, .sheets, .slides: .files
            case .audio, .otherFiles: .other
            default: self
            }
        }

        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .documents: String(localized: "Documents")
            case .images: String(localized: "Images")
            case .sheets: String(localized: "Spreadsheets")
            case .slides: String(localized: "Presentations")
            case .links: String(localized: "Links")
            case .audio: String(localized: "Audio")
            case .files: String(localized: "Files")
            case .other: String(localized: "Other")
            case .otherFiles: String(localized: "Other Files")
            }
        }
        static func of(_ record: ArtifactRecord) -> Self {
            if record.kind == .link { return .links }
            if record.kind == .image { return .images }
            let ext = ArtifactFiles.fileExtension(record.value)
            switch ext {
            case "csv","tsv","xls","xlsx","xlsm","ods","numbers": return .sheets
            case "ppt","pptx","key","odp","pptm": return .slides
            case "mp3","m4a","wav","ogg","aac","flac","opus": return .audio
            case "pdf","doc","docx","odt","rtf","pages","html","htm": return .documents
            default: return ArtifactFiles.textExtensions.contains(ext) ? .documents : .otherFiles
            }
        }
    }
    private enum GroupMode: String, CaseIterable {
        case date, agent, project, type
        var title: String {
            switch self {
            case .date: String(localized: "Date")
            case .agent: String(localized: "Agent")
            case .project: String(localized: "Project")
            case .type: String(localized: "File Type")
            }
        }
    }
    private var grouping: GroupMode = UIDevice.current.userInterfaceIdiom == .phone ? .date :
        (GroupMode(rawValue: UserDefaults.standard.string(forKey: "inkbot.library.group") ?? "") ?? .date)
    private var category = Category.all
    private let history = InkBotListHistory<Category, Item>()
    private var missedGatewayReady = false
    private var selection = Set<String>()
    private var selecting = false
    private func groupName(_ record: ArtifactRecord, projects: [String: String]) -> String {
        switch grouping {
        case .date:
            let date = Date(timeIntervalSince1970: record.timestamp / 1000)
            let calendar = Calendar.current
            if calendar.isDateInToday(date) { return String(localized: "Today") }
            if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
            if calendar.isDate(date, equalTo: Date(), toGranularity: .weekOfYear) { return String(localized: "This Week") }
            if calendar.isDate(date, equalTo: Date(), toGranularity: .month) { return String(localized: "This Month") }
            return String(localized: "Earlier")
        case .agent: return PagesNames.botName(record.profile ?? "default", bots: services?.bots ?? [])
        case .project: return projects[record.id] ?? String(localized: "No Project")
        case .type: return Category.of(record).title
        }
    }
    private func librarySections(_ items: [ArtifactRecord]) -> [(String, [Item])] {
        var projects: [String: String] = [:]
        if grouping == .project, let app = services as? any AppServices {
            var paths: [String: String] = [:]
            for session in app.sessions {
                if let path = session.cwd, !path.isEmpty {
                    paths[SessionStore.writeKey(id: session.id, profile: session.profile)] = path
                }
            }
            for record in items {
                let key = SessionStore.writeKey(id: record.sessionId, profile: record.profile ?? "default")
                projects[record.id] = paths[key]
            }
        }
        var order: [String] = [], groups: [String: [Item]] = [:]
        for record in items.sorted(by: { $0.timestamp > $1.timestamp }) {
            let name = groupName(record, projects: projects)
            if groups[name] == nil { order.append(name) }
            groups[name, default: []].append(record.kind == .image ? .image(record.id) : .row(record.id))
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    private func chooseCategory(_ choice: Category) {
        guard category != choice else { return }
        category = choice
        PagesHaptics.selection()
        select(filter: choice == .images ? .image : choice == .links ? .link : nil)
        if !isPhoneLibrary {
            collectionView.setContentOffset(.init(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        }
    }
    private func inCategory(_ record: ArtifactRecord) -> Bool {
        guard category != .all else { return true }
        let detail = Category.of(record)
        if isPhoneLibrary && detail == .links { return category == .other }
        return detail == category || detail.tab == category
    }
    private lazy var libraryFilterItem: UIBarButtonItem = {
        if isPhoneLibrary {
            let action = UIAction(title: String(localized: "Select"), image: InkGlyph.barImage("checkmark.circle")) { [weak self] _ in
                self?.toggleSelection()
            }
            let item = UIBarButtonItem(primaryAction: action)
            item.accessibilityIdentifier = "library.select"
            item.accessibilityLabel = action.title
            return item
        }
        let item = UIBarButtonItem(image: nil, style: .plain, target: nil, action: nil)
        item.accessibilityIdentifier = "inkbot.library.filter"
        item.accessibilityLabel = String(localized: "More")
        item.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] resolve in
            resolve(self?.libraryMenu() ?? [])
        }])
        return item
    }()

    private func toggleLibraryLayout() {
        guard let collectionView, let dataSource else { return }
        if isPhoneLibrary {
            SpringRowPan.dismissAll(animated: false)
            Haptics.play(.selection)
        }
        libraryCards.toggle()
        UserDefaults.standard.set(libraryCards, forKey: Self.libraryGridKey)
        updateLibraryBar()
        var snapshot = dataSource.snapshot()
        let sections = snapshot.sectionIdentifiers.filter { section in
            if case .day = section { return true }
            return section == .library || section == .libraryRecent
        }
        guard !sections.isEmpty else { return }

        // Retain the same item IDs and viewport across both presentations. A long list may
        // contract to just a few rows, so pin the anchor only as far as the new bounds allow.
        let inset = collectionView.adjustedContentInset
        let top = collectionView.contentOffset.y + inset.top
        var previous: [Item: CGRect] = [:]
        var anchor: (item: Item, offset: CGFloat)?
        for path in collectionView.indexPathsForVisibleItems.sorted() where sections.contains(snapshot.sectionIdentifiers[path.section]) {
            guard let item = dataSource.itemIdentifier(for: path),
                  let frame = collectionView.layoutAttributesForItem(at: path)?.frame, frame.maxY > top else { continue }
            previous[item] = frame.offsetBy(dx: 0, dy: -collectionView.contentOffset.y)
            if anchor == nil { anchor = (item, frame.minY - top) }
        }
        UIView.performWithoutAnimation {
            snapshot.reconfigureItems(sections.flatMap { snapshot.itemIdentifiers(inSection: $0) })
            collectionView.collectionViewLayout.invalidateLayout()
            dataSource.apply(snapshot, animatingDifferences: false)
            collectionView.layoutIfNeeded()
            var target = top - inset.top
            if top > 0, let anchor, let path = dataSource.indexPath(for: anchor.item),
               let frame = collectionView.layoutAttributesForItem(at: path)?.frame {
                // Keep a partly visible card on screen when its new height is much smaller.
                target = frame.minY - max(anchor.offset, -frame.height + 24) - inset.top
            }
            let bottom = collectionView.contentSize.height + inset.bottom - collectionView.bounds.height
            collectionView.contentOffset = CGPoint(x: 0, y: max(-inset.top, min(target, bottom)))
            collectionView.layoutIfNeeded()
        }
        guard !InkBotMotion.reduced else { return }
        // Match the reference grid/list spring. Animate real cells by identity, leaving
        // filters, the header and any in-flight preview requests in place.
        for path in collectionView.indexPathsForVisibleItems where sections.contains(snapshot.sectionIdentifiers[path.section]) {
            guard let item = dataSource.itemIdentifier(for: path),
                  let cell = collectionView.cellForItem(at: path) else { continue }
            let old = previous[item]
            let dx = (old?.midX ?? cell.center.x) - cell.center.x
            let dy = old.map { $0.midY + collectionView.contentOffset.y - cell.center.y } ?? 12
            cell.transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: 0.94, y: 0.94)
            cell.alpha = old == nil ? 0 : 0.45
            UIView.animate(withDuration: 0.62, delay: 0, usingSpringWithDamping: 0.74, initialSpringVelocity: 0, // motion-ok: guarded before iterating the visible cells
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                cell.transform = .identity
                cell.alpha = 1
            }
        }
    }

    private func updateLibraryBar() {
        if !isPhoneLibrary { libraryFilterItem.image = UIImage(systemName: "ellipsis") }
        syncLibraryPageHeader()
        libraryHeader?.update(add: nil, secondary: libraryFilterItem)
        if libraryHeader != nil && UIDevice.current.userInterfaceIdiom == .phone { return }
        let items = [searchCapsule?.searchItem, libraryFilterItem].compactMap { $0 }
        if libraryHeader?.isHidden == false {
            libraryHeader?.replaceParkedRightItems(items)
        } else if navigationItem.rightBarButtonItems ?? [] != items {
            navigationItem.rightBarButtonItems = items
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { if !isPhoneLibrary || !selecting { libraryHeader?.didScroll() } }

    /// [mac-tools] The segments in the bar (the grid as a place's own page, with room for them), not a cell.
    private var barFilter: ArtifactFilterBar?
    /// [Mac AAA 2026-11-16] The bar's one filter, made once (`placeBarFilter`); `barFilter` is it while it is on show.
    private var barFilterView: ArtifactFilterBar?
    private var barFilterWidth: NSLayoutConstraint?
    private var barFilterHost = false
    private var filterInBar: Bool { barFilterHost && view.bounds.width >= Self.barFilterLeast }
    private static let barFilterLeast: CGFloat = MacIdiom.pt(660)
    private var filterWasInBar: Bool?
    /// [mac-tools] The file open beside the grid: its card keeps the mark until another page takes the right pane.
    private var markedId: String?
    private weak var markedPage: UIViewController?
    private static let live = NSHashTable<ArtifactsViewController>.weakObjects()
    /// [pins] One bot's artifacts whatever the shared scope (Bot Info › Artifacts › See All): no scope menu.
    let fixedProfile: String?
    /// [pins] Show in Chat goes here instead of pushing the chat (from a sheet, the chat opens behind it).
    var showInChatOverride: ((ArtifactRecord) -> Void)?
    weak var botInfoHost: UIViewController?
    private var previewHost: UIViewController { botInfoHost ?? self }
    let pins: ArtifactPins
    /// What the owner removed: left out of the list and the pins.
    var hidden: ArtifactHidden { store.hidden }
    private var hiddenObserver: NSObjectProtocol?
    private var pinsObserver: NSObjectProtocol?
    private var drawnScale: CGFloat = 1
    private var themeObserver: NSObjectProtocol?
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let actionFailure = PageActionFailure()
    private var refreshIssue: String?
    private let scopeItem = ScopeBarItem()
    /// [morepages] Search behind the bar's magnifier (3x-morepages §5).
    private var searchCapsule: PageBarCapsule?
    private var scopeObserver: UUID?
    private var query = ""
    private var filter: ArtifactRecord.Kind? {
        didSet { saveFilter() }
    }
    private var records: [String: ArtifactRecord] = [:]
    private var visibleImages: [ArtifactRecord] = []
    private var fileLimit = 100
    private var opening: (id: String, task: Task<Void, Never>)?
    private var openingRow: String?
    private lazy var slowClock: SlowLoadClock = {
        let clock = SlowLoadClock()
        clock.onSlow = { [weak self] in self?.reload(animated: false) }
        return clock
    }()
    private lazy var skeleton = InkBotDelayedShow(after: RosterStateCopy.indicatorAfter, onShow: { [weak self] in self?.reload(animated: false) })

    init(store: ArtifactsStore, scope: PagesScope, services: PagesServices, fixedProfile: String? = nil,
         makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.fixedProfile = fixedProfile
        self.store = store
        self.scope = scope
        self.services = services
        self.makeChat = makeChat
        isGrid = DeviceWord.isMac && fixedProfile == nil
        previews = ArtifactPreviews(client: store.client, account: store.account)
        pins = ArtifactPins.of(accountId: store.account.id)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Artifacts")
        filter = UserDefaults.standard.string(forKey: filterKey).flatMap(ArtifactRecord.Kind.init(rawValue:))
        if isGrid { Self.live.add(self) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The bot whose artifacts show ("all" for every bot).
    private var currentScope: String { fixedProfile ?? scope.effective(bots: services?.bots ?? []) }

    /// The bar's trailing items: the scope menu (none for one fixed bot), search, and `extra`.
    private func updateBarItems(extra: [UIBarButtonItem] = []) {
        if isInkBotLibrary {
            updateLibraryBar()
            return
        }
        // [mac-audit G] Owner 2026-11-02 (Mac audit #18, mac2/3): a page with nothing in it shows no controls with
        // nothing to act on. While the list is empty with no search, filter or one bot narrowing it, its Filter (All
        // Bots) and Search leave the bar; the empty state's own button is the one thing to do. They come back with the
        // first row, and stay while a search or filter is what emptied the list (so it can be undone).
        if DeviceWord.isMac, listShowsState, query.pgTrim.isEmpty, filter == nil, currentScope == PagesScope.all,
           searchCapsule?.isSearchShown != true {
            if navigationItem.rightBarButtonItems ?? [] != extra { navigationItem.rightBarButtonItems = extra }
            return
        }
        if fixedProfile != nil {
            navigationItem.rightBarButtonItems = extra + [searchCapsule?.searchItem ?? navigationItem.searchBarPlacementBarButtonItem]
            return
        }
        scopeItem.update(scope: scope, bots: services?.bots ?? [], on: navigationItem, extra: extra, search: searchCapsule?.searchItem)
    }

    nonisolated static func filterKey(_ account: GatewayAccount) -> String { "pages.artifactsFilter.\(account.id)" }
    private var filterKey: String { Self.filterKey(store.account) }
    private func saveFilter() { guard fixedProfile == nil else { return }; UserDefaults.standard.set(filter?.rawValue ?? "all", forKey: filterKey) }

    override func viewDidLoad() {
        super.viewDidLoad()
        let paneRoot = navigationController == nil
            || (navigationController?.viewControllers.first === self && navigationController is PaneNavigationController)
        // [mac-tools] The grid's bar is a Tool's: the plain title, then the segments (`installBarFilter`).
        barFilterHost = isGrid && paneRoot && !isInkBotLibrary
        let tabRoot = paneRoot && !barFilterHost
        let toolRoot = barFilterHost
        if tabRoot {
            PageChrome.applyListHeader(to: self, title: title ?? String(localized: "Artifacts"))
        } else {
            navigationItem.largeTitleDisplayMode = .never
            scopeItem.compact = !barFilterHost   // UX study #88: "All Bots ⌄" beside search pushed the title off centre
        }
        let page = InkBotPalette.panePage
        view.backgroundColor = page
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.backgroundColor = page
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.accessibilityIdentifier = "artifacts.list"
        collectionView.dragDelegate = self
        if isPhoneLibrary {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(sweepSelection(_:)))
            pan.isEnabled = selecting
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            collectionView.addGestureRecognizer(pan)
            collectionView.panGestureRecognizer.require(toFail: pan)
            selectionPan = pan
        }
        collectionView.dragInteractionEnabled = true
        view.addSubview(collectionView)
        if tabRoot || toolRoot { ListBarAppearance.pinTitle(in: self, grouped: false, softEdgeAround: collectionView) }
        if toolRoot { ListBarAppearance.dropLookTitle(navigationItem) }   // `pinTitle` set the tab's label
        let backdrop = PageBackdrop.install(in: self, clearing: [collectionView])   // [backdrop] Theme › App Background
        pageBackdrop = backdrop
        // [soft-cards] The days' headings lose their band on a card, and get it back off one.
        backdrop.onCardsChange = { [weak self] in
            guard let self else { return }
            guard let dataSource = self.dataSource else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reloadSections(snapshot.sectionIdentifiers)
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.pulled() }, for: .valueChanged)
        collectionView.inkBotInstallRefresh(refresh)
        searchCapsule = PageBarCapsule.search(on: self, page: "artifacts",
                                              placeholder: isInkBotLibrary ? String(localized: "Search Library") : String(localized: "Search Artifacts"), updater: self)   // [morepages] §5
        if isInkBotLibrary, let app = services as? any AppServices {
            libraryHeader = InkBotHeader(host: self, services: app, scrollView: collectionView, title: String(localized: "Work Library"),
                                         search: { [weak self] in self?.searchCapsule?.openSearch() }, add: nil, secondary: libraryFilterItem,
                                         reservesInset: !isPhoneLibrary, phoneTitleID: "inkbot.library.heading")
        }
        if isInkBotLibrary { updateLibraryBar() }
        installLibraryPageHeader()
        configureDataSource()
        if barFilterHost { placeBarFilter() }
        claimStore()
        previews.onUpdate = { [weak self] id in self?.previewUpdated(id) }
        pinsObserver = NotificationCenter.default.addObserver(forName: ArtifactPins.didChange, object: pins, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsReload() }
        }
        hiddenObserver = NotificationCenter.default.addObserver(forName: ArtifactHidden.didChange, object: hidden, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsReload() }
        }
        scopeObserver = scope.observe { [weak self] _ in self?.scopeChanged() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self,
                                ThemeGenerationTrait.self, UITraitAccessibilityContrast.self]) { (vc: ArtifactsViewController, previous) in
            let appearanceChanged = previous.userInterfaceStyle != vc.traitCollection.userInterfaceStyle
                || previous[ThemeGenerationTrait.self] != vc.traitCollection[ThemeGenerationTrait.self]
                || previous.accessibilityContrast != vc.traitCollection.accessibilityContrast
            vc.view.setNeedsLayout()
            if appearanceChanged, vc.viewIfLoaded?.window == nil { return }
            vc.reload(animated: false)
        }
        // [mac] UI Scale (⌘+ / ⌘−) or the look changed: the Grid's cells and the pages in them follow the app's scale.
        drawnScale = InkBotFont.scale
        themeObserver = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.barFilterWidth?.constant = (320 * max(MacIdiom.design, InkBotFont.scale)).rounded()
                if InkBotFont.scale != self.drawnScale {
                    self.drawnScale = InkBotFont.scale
                    self.collectionView.collectionViewLayout.invalidateLayout()
                    self.reload(animated: false)
                } else if self.viewIfLoaded?.window != nil {
                    self.reload(animated: false)
                }
            }
        }
        store.setScope(currentScope)
        store.prepare()
        reload(animated: false)
    }

    isolated deinit {
        if let scopeObserver { scope.stopObserving(scopeObserver) }
        if let pinsObserver { NotificationCenter.default.removeObserver(pinsObserver) }
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
        if let hiddenObserver { NotificationCenter.default.removeObserver(hiddenObserver) }
    }

    /// The store's callbacks go to the page on screen. Verify round 2: a Kanban Tab change can leave a second page on the
    /// same store (tab 3 and one still on More's stack); the one that loaded last took them, and the other stopped
    /// updating and lost its notices.
    private func claimStore() {
        store.onChange = { [weak self] in self?.setNeedsReload() }
        // Indexing can report more than one partial failure. Show one warning after the pass
        // settles, without replacing an error from an explicit action on a file.
        store.onNotice = { [weak self] text, _ in self?.refreshIssue = text }
        store.onSessionsRead = { [weak self] sessions, listedAt in
            guard let self else { return }
            self.previews.forget(sessions: sessions, in: self.store.artifacts, keptBefore: listedAt)
        }
        store.onGatewayReady = { [weak self] in self?.gatewayReady() }
    }

    func gatewayReady() {
        guard isCurrentLibrary else { return }
        missedGatewayReady = viewIfLoaded?.window == nil
        guard !missedGatewayReady else { return }
        store.retryInterruptedPass()
        retryTransientPreviews()
    }

    /// Retry visible image previews after a transient connection failure.
    private func retryTransientPreviews() {
        guard previews.retryTransient(), dataSource != nil else { return }
        let images = collectionView.indexPathsForVisibleItems.compactMap { path -> Item? in
            if case .image? = dataSource.itemIdentifier(for: path) { return dataSource.itemIdentifier(for: path) }
            return nil
        }
        guard !images.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(images)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        libraryHeader?.bindGateways((tabBarController as? MainTabController)?.pages?.inkBotSwitcher(for: self))
        libraryHeader?.willAppear(animated)
        if isPhoneLibrary && selecting { setSelectionTabBar(hidden: true) }
        installBarItemTips()   // [Mac UI check 2026-11-13] the bar's icon buttons name themselves under the pointer
        searchCapsule?.restoreIfTyped()   // [morepages]
        claimStore()
        store.setScope(currentScope)
        store.pageShown()
        if missedGatewayReady, isCurrentLibrary {
            missedGatewayReady = false
            store.retryInterruptedPass()
        }
        reload(animated: false)
        retryTransientPreviews()
        if let selected = collectionView.indexPathsForSelectedItems { selected.forEach { collectionView.deselectItem(at: $0, animated: animated) } }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setSelectionTabBar(hidden: false)
        actionFailure.clear()
        refreshIssue = nil
        cancelSharing()
        libraryHeader?.willDisappear(animated)
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if let pan = selectionPan, gesture === pan {
            guard selecting else { return false }
            let v = pan.velocity(in: collectionView)
            if !libraryCards {
                let startX = pan.location(in: collectionView).x - pan.translation(in: collectionView).x
                if startX <= InkBotListMetrics.inset(collectionView.bounds.width) + 44 { return reservesLayoutSwipe(pan) }
            }
            return abs(v.x) > 1.5 * abs(v.y) && reservesLayoutSwipe(pan)
        }
        return true
    }

    private func scopeChanged() {
        guard fixedProfile == nil, viewIfLoaded?.window != nil else { return }
        actionFailure.clear()
        refreshIssue = nil
        store.setScope(currentScope)
        store.pageShown()
        fileLimit = 100
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        reload(animated: false, resetPhoneSelection: true)
    }

    // MARK: Layout

    /// The heading scrolls with the rows but stays outside the section surface.
    private func cardRows(_ section: NSCollectionLayoutSection, heading: Bool, index: Int, width: CGFloat = .infinity) {
        guard BackdropCards.on(self) else { return }
        let height = heading ? ceil(InkBotSectionHeaderStyle.uiFont.lineHeight) + dp(14) : 0
        if heading {
            section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
        }
        BackdropCards.card(section, on: true, header: heading, excludingHeader: height, width: width)
        // [soft-card-type] A folded or empty block is its title alone: no card under it.
        if collectionView.numberOfItems(inSection: index) == 0 {
            section.decorationItems.removeAll()
            section.contentInsets.bottom = heading ? BackdropCards.pad : 0
        }
    }

    private func makeLayout() -> UICollectionViewLayout {
        let cards = BackdropCardLayout { [weak self] index, environment in   // [soft-cards] one card behind joined sections
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return nil }
            switch section {
            case .libraryRecent:
                let layout = self.libraryLayout(environment)
                if !self.libraryCards { self.cardRows(layout, heading: false, index: index, width: environment.container.effectiveContentSize.width) }
                return ScrollBarLane.keep(layout)
            case .day where self.isInkBotLibrary, .library:
                let layout = self.libraryLayout(environment)
                layout.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(38)),
                    elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)]
                if !self.libraryCards { self.cardRows(layout, heading: true, index: index, width: environment.container.effectiveContentSize.width) }
                return ScrollBarLane.keep(layout)
            case .images where self.isGrid:
                return ScrollBarLane.keep(self.gridImagesLayout(environment))
            case .day where self.isGrid:
                return ScrollBarLane.keep(self.gridCardsLayout(environment))
            case .images:
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / 3), heightDimension: .fractionalWidth(1 / 3)))
                item.contentInsets = NSDirectionalEdgeInsets(top: 1, leading: 1, bottom: 1, trailing: 1)
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                                 heightDimension: .fractionalWidth(1 / 3)), subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                if self.filter == nil {
                    // On All the grid is one part of the page: an "Images" header and the 20 pt gutter its header and
                    // rows have (19 + the image inset), rounded thumbnails (UX study #88). The Images filter keeps the
                    // Photos-style edge-to-edge grid.
                    // [soft-cards] On a card the 4 pt under the pictures is the card's own (below), and the next card one
                    // gap on, as every card (it stood 14 pt off).
                    s.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Self.gridInset - 1, bottom: BackdropCards.on(self) ? 0 : 4, trailing: Self.gridInset - 1)
                    let header = NSCollectionLayoutBoundarySupplementaryItem(
                        layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36)),
                        elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
                    s.boundarySupplementaryItems = [header]
                    s.supplementaryContentInsetsReference = .safeArea   // spans the safe-area width without section insets, clear of Duo's side column
                    // [soft-cards] "Images" and its pictures on a card, with Show All Images as its foot.
                    // The pictures bring 4 pt under them, a row's words about 14: as much under them as over "Images" (17 pt).
                    let foot = self.dataSource?.sectionIdentifier(for: index + 1) == .showAllImages
                    BackdropCards.card(s, on: BackdropCards.on(self), header: true, keepWidth: true, join: foot ? .below : [], extraBottom: foot ? 0 : 10,
                                       width: environment.container.effectiveContentSize.width)
                    // [soft-card-type] An empty grid is its title alone: no card under it.
                    if self.collectionView.numberOfItems(inSection: index) == 0 {
                        s.decorationItems.removeAll()
                        if BackdropCards.on(self) { s.contentInsets.bottom = BackdropCards.pad }
                    }
                } else {
                    s.contentInsets = NSDirectionalEdgeInsets(top: dp(4), leading: 0, bottom: dp(4), trailing: 0)
                }
                return ScrollBarLane.keep(s)
            default:
                var config = UICollectionLayoutListConfiguration(appearance: .plain)
                config.backgroundColor = .clear
                config.separatorConfiguration.color = InkBotPalette.separator
                config.itemSeparatorHandler = { [weak self] path, separator in
                    var s = separator
                    s.topSeparatorVisibility = .hidden
                    s.bottomSeparatorInsets = NSDirectionalEdgeInsets(top: 0, leading: Self.separatorLeading, bottom: 0, trailing: Self.gridInset)   // as Bots and Jobs
                    // [soft-cards] No rule under a card's last row.
                    if let self, BackdropCards.on(self), path.item == self.collectionView.numberOfItems(inSection: path.section) - 1 {
                        s.bottomSeparatorVisibility = .hidden
                    }
                    return s
                }
                if case .day = section {
                    config.headerMode = .supplementary
                    self.configureRowSwipes(&config)
                }
                if case .filter = section { config.showsSeparators = false }
                if case .state = section { config.showsSeparators = false }
                if case .showAllImages = section { config.showsSeparators = false }
                if case .count = section { config.showsSeparators = false }
                config.headerTopPadding = 0
                let s = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
                if case .day = section {
                    self.cardRows(s, heading: true, index: index, width: environment.container.effectiveContentSize.width)
                }
                let above = index > 0 ? self.dataSource?.sectionIdentifier(for: index - 1) : nil
                switch section {
                case .showAllImages where above == .images:
                    // The foot's words stand in a 44 pt row: its own room under them is enough.
                    BackdropCards.card(s, on: BackdropCards.on(self), join: .above, extraBottom: -BackdropCards.pad)
                    if BackdropCards.on(self), self.collectionView.numberOfItems(inSection: index) == 0 {
                        s.decorationItems.removeAll()
                        s.contentInsets.bottom = 0   // its join above leaves no gap to restore
                    }
                case .more:
                    BackdropCards.card(s, on: BackdropCards.on(self))
                    if BackdropCards.on(self), self.collectionView.numberOfItems(inSection: index) == 0 {
                        s.decorationItems.removeAll()
                        s.contentInsets.bottom = 0
                    }
                default: break
                }
                return ScrollBarLane.keep(s)
            }
        }
        BackdropCards.register(in: cards)   // [backdrop-cards]
        return cards
    }

    // MARK: The Mac's grid

    /// One mixed grid in source order. At 390 pt the columns are 169 pt, with a 12 pt
    /// gutter. A split pane can fall back to one column without clipping either edge.
    private func libraryLayout(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width - ScrollBarLane.listTrailing
        let inset = InkBotListMetrics.inset(width)
        if !libraryCards {
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = .clear
            config.showsSeparators = false
            configureRowSwipes(&config)
            return .list(using: config, layoutEnvironment: environment)
        }
        let gap = InkBotSpacing.itemGap
        let available = max(1, width - 2 * inset)
        let accessibility = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let minimum: CGFloat = accessibility ? 280 : width < 370 ? 134 : 155
        let fitting = max(1, Int((available + gap) / (minimum + gap)))
        let columns = environment.traitCollection.userInterfaceIdiom == .phone ? min(fitting, 3) : fitting
        // A 100%-wide self-sizing hosting cell can reassert the full group width.
        // Give every column its own bounded width, including the gaps in the budget.
        let scale = max(1, environment.traitCollection.displayScale)
        let slot = max(1, floor((available - CGFloat(columns - 1) * gap) * scale / CGFloat(columns)) / scale)
        let titleHeight = InkBotFont.preferred(.subheadline, compatibleWith: environment.traitCollection).lineHeight
        let captionHeight = InkBotFont.preferred(.caption1, compatibleWith: environment.traitCollection).lineHeight
        let textHeight = 2 * ceil(titleHeight) + ceil(captionHeight) * (accessibility ? 2 : 1)
        let height = InkBotLibraryItem.previewHeight + 3 * InkBotSpacing.itemGap + InkBotSpacing.titleGap + textHeight
        let size = NSCollectionLayoutSize(widthDimension: .absolute(slot), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.horizontal(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
            subitems: (0..<columns).map { _ in NSCollectionLayoutItem(layoutSize: size) }
        )
        group.interItemSpacing = .fixed(gap)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = gap
        section.contentInsets = .init(top: 10, leading: inset, bottom: 12, trailing: inset)
        return section
    }

    /// [mac-tools] Thumbnails 150 pt or wider, as many across as fit (three at least, as the list's grid).
    private func gridImagesLayout(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width - 2 * Self.gridInset - ScrollBarLane.listTrailing   // [mac] the scroller's lane
        let columns = max(3, Int((width + Self.gridSpacing) / (150 + Self.gridSpacing)))
        let side = max(1, floor((width - CGFloat(columns - 1) * Self.gridSpacing) / CGFloat(columns)))
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(side), heightDimension: .absolute(side)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side)),
                                                       repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Self.gridSpacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Self.gridSpacing
        section.contentInsets = NSDirectionalEdgeInsets(top: filter == nil ? 0 : 8, leading: Self.gridInset, bottom: dp(14), trailing: Self.gridInset)
        if filter == nil { section.boundarySupplementaryItems = [gridHeader()] }
        section.supplementaryContentInsetsReference = .none
        return section
    }

    /// [mac-tools] A day's files and links as cards 300 pt or wider: one column beside an open file, four or so
    /// across the whole window.
    private func gridCardsLayout(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = environment.container.effectiveContentSize.width - 2 * Self.gridInset - ScrollBarLane.listTrailing   // [mac] the scroller's lane
        let minimum: CGFloat = 300
        let columns = max(1, Int((width + Self.gridSpacing) / (minimum + Self.gridSpacing)))
        let card = max(1, floor((width - CGFloat(columns - 1) * Self.gridSpacing) / CGFloat(columns)))
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(card), heightDimension: .estimated(64)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64)),
                                                       subitems: [item])
        group.interItemSpacing = .fixed(Self.gridSpacing)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Self.gridSpacing
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Self.gridInset, bottom: dp(14), trailing: Self.gridInset)
        section.boundarySupplementaryItems = [gridHeader()]
        section.supplementaryContentInsetsReference = .none
        return section
    }

    private func gridHeader() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(36)),
                                                    elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
    }

    /// [mac-tools] The bar leads with the page's name and, while there is room, the segments; narrowed beside an open
    /// file the segments are the list's first row again.
    private func placeBarFilter() {
        let inBar = filterInBar
        guard inBar != filterWasInBar else { return }
        let first = filterWasInBar == nil
        filterWasInBar = inBar
        // [Mac AAA 2026-11-16] (lists L12) One filter in the bar for the page's life, shown or hidden: a new bar item
        // each time the list came back wide (a file open beside it, then closed) stood on a square, lighter platter of
        // the bar's own, behind the segments, for as long as the page was on show.
        if barFilterView == nil {
            let made = ArtifactFilterBar(inTitleBar: true) { [weak self] index in self?.pickSegment(index) }
            made.translatesAutoresizingMaskIntoConstraints = false
            let width = made.widthAnchor.constraint(equalToConstant: (320 * max(MacIdiom.design, InkBotFont.scale)).rounded())
            width.priority = .init(999)   // the stack's own zero width wins while it is hidden
            width.isActive = true
            barFilterWidth = width
            barFilterView = made
            navigationItem.leftBarButtonItem = MacToolBar.lead(title: title ?? String(localized: "Artifacts"), popUp: made)
            navigationItem.titleView = UIView()   // the middle stays empty; `title` still names the page (VoiceOver)
        }
        barFilterView?.select([nil, .image, .file, .link].firstIndex(of: filter) ?? 0)
        barFilterView?.isHidden = !inBar
        barFilter = inBar ? barFilterView : nil
        if !first { reload(animated: false) }
    }

    private func pickSegment(_ index: Int) {
        PagesHaptics.selection()
        filter = [nil, .image, .file, .link][index]
        fileLimit = 100
        collectionView.collectionViewLayout.invalidateLayout()   // the grid's gutter and header follow the filter
        reload(animated: false)
    }

    private nonisolated static let cardEdge = UIColor { @Sendable traits in
        let desktop = ThemeTable.withSet(generation: traits[ThemeGenerationTrait.self]) { $0.state.desktopLook }
        return desktop || traits.userInterfaceStyle != .dark ? InkBotPalette.separator.resolvedColor(with: traits) : .clear
    }

    /// [mac-tools] `page` shows beside the grid for `record`: its card is marked and the page gets a ✕ that closes it.
    private func showBeside(_ page: UIViewController, for record: ArtifactRecord) {
        if isGrid, MainTabController.current?.split?.isDouble == true {
            let close = UIBarButtonItem(image: UIImage(systemName: "xmark"), primaryAction: UIAction { _ in
                MainTabController.current?.split?.closeDetail(animated: true)
            })
            close.accessibilityLabel = String(localized: "Close File")
            close.accessibilityIdentifier = "artifacts.file.close"
            page.navigationItem.leftBarButtonItem = close
            markedId = record.id
            markedPage = page
        }
        navigationController?.pushViewController(page, animated: true)
        restoreMark()
    }

    private func restoreMark() {
        guard isGrid, let collectionView else { return }
        let marked = markedId.flatMap { dataSource.indexPath(for: .row($0)) }
        for path in collectionView.indexPathsForSelectedItems ?? [] where path != marked {
            collectionView.deselectItem(at: path, animated: false)
        }
        if let marked, collectionView.indexPathsForSelectedItems?.contains(marked) != true {
            collectionView.selectItem(at: marked, animated: false, scrollPosition: [])
        }
    }

    /// The right pane shows `root` now: a grid whose file is no longer the one on show drops its mark.
    static func markOnShow(_ root: UIViewController?, keepsSelection: Bool) {
        for page in live.allObjects where page.isViewLoaded && page.markedId != nil {
            if !keepsSelection || page.markedPage == nil || page.markedPage !== root {
                page.markedId = nil
                page.markedPage = nil
                page.restoreMark()
            }
        }
    }

    nonisolated static let gridInset: CGFloat = MacInset.side
    static var separatorLeading: CGFloat { DeviceWord.isMac ? gridInset + Density.ios(36, 30) + 12 : 76 }
    nonisolated static let gridSpacing: CGFloat = MacIdiom.pt(12)

    private func configureRowSwipes(_ config: inout UICollectionLayoutListConfiguration) {
        if UIDevice.current.userInterfaceIdiom != .phone {
            config.leadingSwipeActionsConfigurationProvider = { [weak self] path in
                guard let self, let record = self.recordForSwipe(at: path) else { return nil }
                let swipe = UISwipeActionsConfiguration(actions: [self.pinAction(record)])
                swipe.performsFirstActionWithFullSwipe = true
                return swipe
            }
        }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.fileSwipe(at: path) }
        config.springRows(in: collectionView)
    }

    private func recordForSwipe(at path: IndexPath) -> ArtifactRecord? {
        switch dataSource.itemIdentifier(for: path) {
        case .row(let id)?, .image(let id)?: records[id]
        default: nil
        }
    }

    func showPinLimit() {
        guard isCurrentLibrary, viewIfLoaded?.window != nil else { return }
        actionFailure.show(PinActions.fullWords, message: PinActions.fullDetail, in: self,
                           identifier: "library.pin.limit", tone: .warning)
    }

    private func pinAction(_ record: ArtifactRecord) -> UIContextualAction {
        let pinned = pins.isPinned(record)
        let action = UIContextualAction(style: .normal, title: pinned ? String(localized: "Unpin") : String(localized: "Pin")) { [weak self] _, _, done in
            guard let self, UIDevice.current.userInterfaceIdiom != .phone ||
                    (!self.selecting && self.records[record.id] != nil && self.pins.isPinned(record) == pinned)
            else { done(false); return }
            PinActions.toggle(record, pins: self.pins, from: self)
            done(true)
        }
        action.image = UIImage(systemName: pinned ? "pin.slash.fill" : "pin.fill")
        action.backgroundColor = pinned ? InkBotPalette.actionNeutral : InkBotPalette.actionOrange
        return action
    }

    private func fileSwipe(at path: IndexPath) -> UISwipeActionsConfiguration? {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        // The recognizer stays installed when the library switches from rows to tiles.
        if phone && (selecting || (isPhoneLibrary && libraryCards) || collectionView.hasActiveDrag || collectionView.hasActiveDrop) {
            return nil
        }
        guard let record = recordForSwipe(at: path) else { return nil }
        let remove = PinActions.removeSwipe { [weak self] in
            guard let self, !phone || (!self.selecting && self.recordForSwipe(at: path)?.id == record.id) else { return }
            self.confirmRemove(record, source: self.collectionView.cellForItem(at: path))
        }
        guard phone else { return remove }
        let swipe = UISwipeActionsConfiguration(actions: remove.actions + [pinAction(record)])
        swipe.performsFirstActionWithFullSwipe = false
        return swipe
    }

    private func confirmRemove(_ record: ArtifactRecord, source: UIView?) {
        PinActions.confirmRemove(record, hidden: hidden, pins: pins, from: self, source: source)
    }

    private func configureDataSource() {
        let filterCell = UICollectionView.CellRegistration<SoftCardListCell, String> { [weak self] cell, _, _ in
            guard let self else { return }
            if self.isInkBotLibrary {
                let categories = self.isPhoneLibrary ? Category.phoneTabs : Category.tabs
                let phone = self.isPhoneLibrary
                let selected = self.category
                // The segment already shows a simple selection. Keep the clear token for extra filters.
                let simple = self.currentScope == PagesScope.all && categories.contains(selected)
                let text = simple ? "" : self.libraryFilterSummary
                let choosing = self.selecting
                let allIDs = self.selectableIDs
                let count = self.selection.count
                let allChosen = !allIDs.isEmpty && count == allIDs.count
                cell.contentConfiguration = UIHostingConfiguration { [weak self] in
                    VStack(alignment: .leading, spacing: 4) {
                        if choosing && !phone {
                            let done = Button(String(localized: "Done")) { self?.toggleSelection() }
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityIdentifier("library.done")
                            let selectAll = Button(allChosen ? String(localized: "Deselect All") : String(localized: "Select All")) {
                                self?.toggleSelectAll()
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(allIDs.isEmpty)
                            .accessibilityIdentifier("library.selectAll")
                            let remove = Button(role: .destructive) { self?.removeSelection() } label: {
                                Text(String(localized: "Remove"))
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(count == 0)
                            .accessibilityIdentifier("library.remove")
                            let analyze = Button(String(localized: "Analyze")) { self?.processSelection() }
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(count == 0)
                            .accessibilityIdentifier("library.analyze")
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: InkBotSpacing.controlGap) {
                                    done
                                    Text(String(count))
                                    Spacer()
                                    selectAll
                                    analyze
                                    remove
                                }
                                VStack(alignment: .leading, spacing: InkBotSpacing.titleGap) {
                                    HStack { done; Spacer(); Text(String(count)); analyze }
                                    HStack(spacing: InkBotSpacing.controlGap) { selectAll; Spacer(); remove }
                                }
                            }
                            .inkBotColumn(fallback: 16)
                            .padding(.top, 0)
                        } else if !phone {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 4) {
                                    ForEach(categories, id: \.self) { choice in
                                        Button { self?.chooseCategory(choice) } label: {
                                            Text(choice.title).font(Font.inkBot(.subheadline).weight(.medium))
                                                .padding(.horizontal, InkBotSpacing.itemGap).padding(.vertical, InkBotSpacing.controlGap)
                                                .foregroundStyle(choice == selected ? Color.inkBotTintText : Color.inkBotLabel2)
                                                .background(choice == selected ? Color.inkBotAccentSoft : Color.clear, in: Capsule())
                                        }.accessibilityIdentifier("library.category." + choice.rawValue)
                                    }
                                }.padding(.horizontal, 12).frame(minHeight: 44)
                            }
                            if !text.isEmpty {
                                PageFilterToken(text: text, identifier: "inkbot.library.clear") { self?.clearLibraryFilters() }
                            }
                        } else if !text.isEmpty {
                            // [library-header] The heading and segments stay pinned above the list; only extra filters
                            // and selection controls belong to this scrolling row.
                            PageFilterToken(text: text, identifier: "inkbot.library.clear") { self?.clearLibraryFilters() }
                        }
                    }
                    .padding(.bottom, phone ? BackdropCards.topGap : 0)
                    .buttonStyle(.plain)
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            }
            let bar = (cell.contentView.subviews.first as? ArtifactFilterBar) ?? self.makeFilterBar(in: cell)
            bar.select([nil, .image, .file, .link].firstIndex(of: self.filter) ?? 0)
            cell.backgroundConfiguration = .clear()
        }
        let imageCell = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let record = self.records[id] else { return }
            self.configureThumbnail(cell, record)
        }
        let actionRowBackground: (UICollectionViewCell, UICellConfigurationState) -> Void = { cell, state in
            #if targetEnvironment(macCatalyst)
            if DeviceWord.isMac {
                var s = state
                s.isSelected = false
                cell.backgroundConfiguration = MacListFocus.background(cell, s)
                return
            }
            #endif
            if Theme.isDesktop { cell.backgroundConfiguration = DesktopLayout.rowBackground(state); return }
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = state.isHighlighted ? InkBotPalette.cellPressed : .clear
            cell.backgroundConfiguration = background
        }
        let showAllCell = UICollectionView.CellRegistration<SoftCardListCell, Int> { cell, _, count in
            var content = UIListContentConfiguration.cell().inkBotScaled()
            content.text = String(localized: "Show All \(count) Images")
            content.textProperties.color = InkBotPalette.tint
            cell.contentConfiguration = content
            cell.accessories = [Self.showAllChevron]
            cell.accessibilityIdentifier = "artifacts.show-all-images"
            cell.configurationUpdateHandler = actionRowBackground
        }
        let rowCell = UICollectionView.CellRegistration<SoftCardListCell, String> { [weak self] cell, _, id in
            guard let self, let record = self.records[id] else { return }
            self.configureRow(cell, record, missing: false)
        }
        let moreCell = UICollectionView.CellRegistration<SoftCardListCell, String> { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { ProgressView().frame(maxWidth: .infinity).padding(.vertical, dp(12)) }.inkBotMargins()
            cell.backgroundConfiguration = .clear()
        }
        let stateCell = UICollectionView.CellRegistration<SoftCardListCell, String> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = BackdropState.wrap(self.stateConfiguration())   // [backdrop-cards]
            cell.backgroundConfiguration = .clear()
        }
        let countCell = UICollectionView.CellRegistration<SoftCardListCell, String> { cell, _, text in
            cell.contentConfiguration = UIHostingConfiguration { PageCountView(text: text) }.inkBotMargins().margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let skeletonCell = UICollectionView.CellRegistration<SoftCardListCell, Int> { [weak self] cell, _, stage in
            cell.contentConfiguration = UIHostingConfiguration {
                if stage == 0 {
                    ProgressView().padding().accessibilityLabel("Loading")
                } else {
                    PageSlowNote(retry: { [weak self] in
                        guard let self else { return }
                        self.slowClock.restart()
                        self.reload(animated: false)
                        self.store.refresh(explicit: true)
                    }, identifier: "artifacts.slow")
                }
            }.inkBotMargins().margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, path in
            guard let self else { return }
            var content = UIListContentConfiguration.header().inkBotScaled()
            switch self.dataSource.sectionIdentifier(for: path.section) {
            case .day(let day)?: content.text = day
            case .library?: content.text = String(localized: "Pinned")
            case .images?: content.text = String(localized: "Images")
            default: return
            }
            // [design-study step 2] The one section header's type and ink (`InkBotSectionHeaderStyle`); the look's capitals below.
            content.textProperties.font = InkBotSectionHeaderStyle.uiFont
            content.textProperties.color = InkBotPalette.label2
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: dp(8), leading: Self.gridInset, bottom: dp(6), trailing: Self.gridInset)
            if self.isInkBotLibrary {
                let inset = InkBotListMetrics.inset(self.collectionView.bounds.width)
                content.directionalLayoutMargins.leading = inset
                content.directionalLayoutMargins.trailing = inset
            } else if case .images? = self.dataSource.sectionIdentifier(for: path.section), !self.isGrid, BackdropCards.on(self) {
                content.directionalLayoutMargins.top = 11
            }
            if let section = self.dataSource.sectionIdentifier(for: path.section), let head = self.countedHead(section) {
                content.attributedText = head
            } else if Theme.isDesktop {
                content.attributedText = NSAttributedString(string: DesktopLayout.labelText(content.text ?? ""), attributes: DesktopLayout.labelAttributes())
            }
            header.contentConfiguration = content.inkBotMacSectionHeader()   // [mac] Stress test 2026-10-28 #52
            header.accessories = []
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = BackdropCards.on(self) ? .clear : InkBotPalette.page
            header.backgroundConfiguration = background
        }
        let libraryCell = UICollectionView.CellRegistration<InkBotLibraryCell, Item> { [weak self] cell, _, item in
            self?.configureLibraryCell(cell, item: item)
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] cv, path, item in
            if self?.isInkBotLibrary == true {
                switch item {
                case .image, .row: return cv.dequeueConfiguredReusableCell(using: libraryCell, for: path, item: item)
                default: break
                }
            }
            switch item {
            case .filter: return cv.dequeueConfiguredReusableCell(using: filterCell, for: path, item: "filter")
            case .image(let id): return cv.dequeueConfiguredReusableCell(using: imageCell, for: path, item: id)
            case .showAllImages(let n): return cv.dequeueConfiguredReusableCell(using: showAllCell, for: path, item: n)
            case .row(let id): return cv.dequeueConfiguredReusableCell(using: rowCell, for: path, item: id)
            case .loadMore: return cv.dequeueConfiguredReusableCell(using: moreCell, for: path, item: "more")
            case .state: return cv.dequeueConfiguredReusableCell(using: stateCell, for: path, item: "state")
            case .skeleton(let n): return cv.dequeueConfiguredReusableCell(using: skeletonCell, for: path, item: n)
            case .count(let text): return cv.dequeueConfiguredReusableCell(using: countCell, for: path, item: text)
            }
        }
        dataSource.supplementaryViewProvider = { cv, _, path in cv.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    /// Show All and See All end in the tinted chevron; [mac] Mac polish #119: the Mac's quiet one, as its other rows.
    private static var showAllChevron: UICellAccessory {
        DeviceWord.isMac ? .inkBotDisclosure() : .disclosureIndicator(options: .init(tintColor: InkBotPalette.tint))
    }

    private var libraryFilterSummary: String {
        let kind = category == .all ? nil : category.title
        let bot = currentScope == PagesScope.all ? nil : PagesNames.botName(currentScope, bots: services?.bots ?? [])
        return [kind, bot].compactMap { $0 }.joined(separator: " · ")
    }

    private func clearLibraryFilters() {
        category = .all
        // Scope changes notify all pages synchronously. Clear the local state first.
        filter = nil
        if currentScope != PagesScope.all {
            scope.set(PagesScope.all)
        } else {
            fileLimit = 100
            reload(animated: false, resetPhoneSelection: true)
        }
    }

    func libraryMenu() -> [UIMenuElement] {
        guard !isPhoneLibrary else { return [] }
        let list = String(localized: "List")
        let layout = UIAction(title: libraryCards ? list : String(localized: "Grid"),
                              image: UIImage(systemName: libraryCards ? "list.bullet" : "square.grid.2x2")) { [weak self] _ in
            self?.toggleLibraryLayout()
        }
        layout.accessibilityIdentifier = "inkbot.library.layout"
        let selectTitle = String(localized: "Select Files")
        let select = UIAction(title: selecting ? String(localized: "Cancel") : selectTitle,
                              image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
            self?.toggleSelection()
        }
        select.accessibilityIdentifier = "library.select"
        let groupingActions = GroupMode.allCases.map { mode in
            let action = UIAction(title: mode.title, state: grouping == mode ? .on : .off) { [weak self] _ in
                self?.grouping = mode
                UserDefaults.standard.set(mode.rawValue, forKey: "inkbot.library.group")
                self?.reload(animated: false)
            }
            action.accessibilityIdentifier = "library.group." + mode.rawValue
            return action
        }
        return [layout, select, UIMenu(title: String(localized: "Group By"), options: .singleSelection, children: groupingActions)]
    }

    private func makeFilterBar(in cell: UICollectionViewListCell) -> ArtifactFilterBar {
        let bar = ArtifactFilterBar { [weak self] index in self?.pickSegment(index) }
        bar.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: dp(4)),
            bar.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -dp(10)),
            bar.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
        ])
        return bar
    }

    private func selectionID(at point: CGPoint) -> String? {
        guard let path = collectionView.indexPathForItem(at: point) else { return nil }
        switch dataSource.itemIdentifier(for: path) {
        case .row(let id), .image(let id): return id
        default: return nil
        }
    }

    // Recompute from the gesture's initial marks so reversing direction restores crossed rows.
    @objc private func sweepSelection(_ pan: UIPanGestureRecognizer) {
        guard selecting else { sweep = nil; return }
        let point = pan.location(in: collectionView)
        if pan.state == .began {
            let delta = pan.translation(in: collectionView)
            guard let id = selectionID(at: CGPoint(x: point.x - delta.x, y: point.y - delta.y)) else { return }
            sweep = (ArtifactLibrarySelection(loaded: selectableIDs, marked: selection), id)
        }
        defer { if pan.state != .began && pan.state != .changed { sweep = nil } }
        guard let sweep else { return }
        let next: Set<String>
        if pan.state == .cancelled || pan.state == .failed {
            next = Set(sweep.baseline.selected)
        } else if let id = selectionID(at: point) ?? (pan.state == .began ? sweep.anchor : nil) {
            next = sweep.baseline.swept(from: sweep.anchor, to: id)
        } else { return }
        let changed = selection.symmetricDifference(next)
        guard !changed.isEmpty else { return }
        selection = next
        listSelectionChanged(changed: changed)
    }

    /// Preserve the original item identifiers for context menus, opening, drag and drop,
    /// sharing, pin updates and the image viewer. Only presentation differs on the Library tab.
    private func toggleSelection() {
        let offset = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        selecting.toggle()
        selection.removeAll()
        if isPhoneLibrary {
            SpringRowPan.dismissAll(animated: false)
            cancelSharing()
            sweep = nil
            selectionPan?.isEnabled = selecting
            collectionView.dragInteractionEnabled = !selecting
            libraryHeader?.alpha = selecting ? 0 : 1
            libraryHeader?.accessibilityElementsHidden = selecting
            setSelectionTabBar(hidden: selecting && view.window != nil)
            syncLibraryPageHeader()
            view.setNeedsLayout()
        }
        reload(animated: false)
        listSelectionChanged()
        if isPhoneLibrary {
            view.layoutIfNeeded()
            let inset = collectionView.adjustedContentInset
            let bottom = collectionView.contentSize.height - collectionView.bounds.height + inset.bottom
            collectionView.contentOffset.y = max(-inset.top, min(offset - inset.top, bottom))
        }
    }

    private func listSelectionChanged(changed: Set<String>? = nil) {
        actionFailure.clear()
        cancelSharing()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter {
            switch $0 {
            case .row(let id), .image(let id): changed?.contains(id) ?? true
            case .filter: !isPhoneLibrary
            default: false
            }
        })
        dataSource.apply(snapshot, animatingDifferences: false)
        updateSelectionControls()
    }

    /// Every item the list is showing now (pins first, then the filtered library), in list order.
    private var selectableIDs: [String] { selectableIDs(in: dataSource.snapshot()) }

    private func selectableIDs(in snapshot: NSDiffableDataSourceSnapshot<Section, Item>) -> [String] {
        var seen = Set<String>()
        var ids: [String] = []
        for item in snapshot.itemIdentifiers {
            let id: String
            switch item {
            case .row(let value), .image(let value): id = value
            default: continue
            }
            if seen.insert(id).inserted { ids.append(id) }
        }
        return ids
    }

    private func toggleSelectAll() {
        let all = selectableIDs
        if isPhoneLibrary {
            selection = ArtifactLibrarySelection(loaded: all, marked: selection).toggledAll
        } else {
            selection = Set(all).isSubset(of: selection) ? [] : Set(all)
        }
        PagesHaptics.selection()
        listSelectionChanged()
    }

    private var chosen: [ArtifactRecord] { selection.compactMap { records[$0] } }

    private var canProcessLibrarySelection: Bool {
        selecting && isCurrentLibrary && services?.readOnlyGateway == false
    }

    private func processSelection(expected: Set<String>? = nil) {
        if isPhoneLibrary {
            let current = ArtifactLibrarySelection(loaded: selectableIDs, marked: selection)
            guard canProcessLibrarySelection, !current.selected.isEmpty,
                  expected == nil || expected == Set(current.selected) else { return }
            let files = current.selected.compactMap { records[$0] }
            guard files.count == current.selected.count,
                  files.allSatisfy({ !$0.value.pgTrim.isEmpty && !hidden.isHidden($0) }) else {
                actionFailure.show(String(localized: "File unavailable"), in: self, identifier: "library.selection.failure")
                return
            }
            process(files)
        } else {
            process(chosen)
        }
    }

    private var batchFiles: [ArtifactRecord]? {
        guard selecting, isCurrentLibrary, !selection.isEmpty else { return nil }
        let files = selectableIDs.filter(selection.contains).compactMap { records[$0] }
        guard files.count == selection.count,
              files.allSatisfy({ !$0.value.pgTrim.isEmpty && !hidden.isHidden($0) }) else { return nil }
        return files
    }

    private func cancelSharing() {
        sharing?.cancel()
        sharing = nil
    }

    private func shareSelection() {
        guard sharing == nil, let files = batchFiles else { return }
        actionFailure.clear()
        let expected = selection
        let account = store.account
        let client = store.client
        sharing = Task { [weak self] in
            defer {
                if !Task.isCancelled {
                    self?.sharing = nil
                    self?.updateSelectionControls()
                }
            }
            var items: [Any] = []
            do {
                for record in files {
                    guard !Task.isCancelled, self?.isCurrentLibrary == true, self?.selection == expected else { return }
                    if ArtifactFiles.isHosted(record) || record.kind == .link {
                        items.append(URL(string: record.value) ?? record.value)
                    } else {
                        let data: Data
                        if record.value.hasPrefix("data:") {
                            data = try await ArtifactFiles.imageData(client, record)
                        } else {
                            data = try await ArtifactFiles.download(client, record)
                        }
                        guard !Task.isCancelled, self?.isCurrentLibrary == true else { return }
                        let url = ArtifactFiles.previewURL(account: account, record: record)
                        try await ArtifactFiles.save(data, to: url)
                        items.append(url)
                    }
                }
            } catch {
                guard !Task.isCancelled, let self, self.isCurrentLibrary, self.selection == expected else { return }
                let reason = PageStates.scrubbed(ArtifactFiles.failureText(error, image: false))
                self.actionFailure.show(String(localized: "Couldn’t prepare files for sharing"), message: reason,
                                        in: self, identifier: "library.share.failure") { [weak self] in
                    guard let self, self.selection == expected, self.batchFiles == files else { return }
                    self.shareSelection()
                }
                return
            }
            guard !Task.isCancelled, let self, self.selection == expected, self.batchFiles != nil,
                  self.view.window != nil, self.presentedViewController == nil else { return }
            let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
            SheetStyle.anchorPopover(sheet, item: nil, sourceView: self.shareButton, in: self)
            sheet.completionWithItemsHandler = { [weak self] _, completed, _, error in
                let failed = error != nil
                Task { @MainActor in
                    guard let self, self.isCurrentLibrary, self.selecting, self.selection == expected else { return }
                    if failed {
                        // The external destination may already have received the files.
                        self.actionFailure.show(String(localized: "Check the destination before sharing again."),
                                                in: self, identifier: "library.share.unconfirmed", tone: .warning)
                    } else if completed { self.toggleSelection() }
                }
            }
            self.present(sheet, animated: true)
        }
        updateSelectionControls()
    }

    /// Removes every chosen item from the library (never the gateway file), after one confirmation.
    private func removeSelection() {
        let files = isPhoneLibrary ? (batchFiles ?? []) : chosen
        guard !files.isEmpty else { return }
        let title = files.count == 1 ? PinActions.removeTitle(files[0].label)
            : String(localized: "Remove \(files.count) Artifacts?")
        TextPrompt.confirm(title: title, message: PinActions.removeMessage, action: String(localized: "Remove"), from: self) { [weak self] in
            guard let self else { return }
            if self.isPhoneLibrary {
                guard self.isCurrentLibrary, self.selecting, Set(files.map(\.id)) == self.selection else { return }
            }
            for record in files { self.hidden.hide(record, pins: self.pins) }
            PagesHaptics.selection()
            InkBotAnnounce.say(String(localized: "Removed"))
            if self.selecting { self.toggleSelection() }
        }
    }

    private func libraryActions(_ record: ArtifactRecord, missing: Bool) -> [UIMenuElement] {
        guard !missing else { return [] }
        var result: [UIMenuElement] = []
        if services?.readOnlyGateway == false {
            let ask = UIAction(title: String(localized: "Continue with Agent"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                self?.process([record])
            }
            ask.accessibilityIdentifier = "library.ask"
            result.insert(ask, at: 0)
            let draftTitle = UIDevice.current.userInterfaceIdiom == .phone
                ? String(localized: "inkbot.iphone.library.add-to-draft", defaultValue: "Add to Chat Draft") : String(localized: "Add to Chat")
            result.insert(UIAction(title: draftTitle, image: UIImage(systemName: "bubble.left.and.text.bubble.right")) { [weak self] _ in
                guard let self, self.isCurrentLibrary else { return }
                self.actionFailure.clear()
                if let issue = self.openLibraryDraft([record], request: "", agent: nil) {
                    guard self.services?.readOnlyGateway == false, !self.hidden.isHidden(record), !record.value.pgTrim.isEmpty else {
                        self.actionFailure.show(issue, in: self, identifier: "library.draft.failure")
                        return
                    }
                    self.actionFailure.show(issue, in: self, identifier: "library.draft.failure",
                                            actionTitle: String(localized: "Choose a Bot")) { [weak self] in
                        guard let self, self.isCurrentLibrary, self.records[record.id] == record,
                              !self.hidden.isHidden(record) else { return }
                        self.process([record])
                    }
                }
            }, at: 1)
        }
        return result
    }

    private var librarySourceChatTitle: String {
        if isInkBotLibrary && UIDevice.current.userInterfaceIdiom == .phone {
            return String(localized: "inkbot.iphone.library.open-source-chat", defaultValue: "Open Source Chat")
        }
        return String(localized: "Show in Chat")
    }

    private func fileDetails(_ record: ArtifactRecord, preview: InkFilePage? = nil) {
        let host: UIViewController = preview ?? previewHost
        guard isCurrentLibrary, host.presentedViewController == nil else { return }
        let profile = record.profile ?? "default"
        let when = Date(timeIntervalSince1970: record.timestamp / 1000).formatted(date: .abbreviated, time: .shortened)
        let url = ArtifactFiles.previewURL(account: store.account, record: record)
        let bytes = fileSizes[record.id] ?? (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        var info = [Category.of(record).title, when, PagesNames.botName(profile, bots: services?.bots ?? []), store.displayTitle(record)]
        if let bytes { info.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
        let alert = UIAlertController(title: record.label, message: info.filter { !$0.isEmpty }.joined(separator: "\n"), preferredStyle: .alert)
        if let context = MorePages.context, context.account.id == store.account.id {
            for task in TasksHub.loadedTasks(in: context) ?? [] {
                guard let link = TaskChatLinks.link(task, account: context.account),
                      link.profile == profile, link.sessionId == record.sessionId,
                      task.made.contains(where: { $0.ref == record.value }) else { continue }
                alert.addAction(UIAlertAction(title: task.title, style: .default) { [weak self, weak preview] _ in
                    guard let self, self.isCurrentLibrary, MorePages.context?.account.id == self.store.account.id else { return }
                    preview?.navigationController?.dismiss(animated: false)
                    _ = TasksHub.open(taskID: task.id)
                })
            }
        }
        if !record.sessionId.isEmpty {
            alert.addAction(UIAlertAction(title: librarySourceChatTitle, style: .default) { [weak self, weak preview] _ in
                guard let self else { return }
                if let preview {
                    guard self.stageSourceChat(record) else { return }
                    preview.navigationController?.dismiss(animated: !InkBotMotion.reduced)
                } else {
                    self.showInChat(record)
                }
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Done"), style: .cancel))
        host.present(alert, animated: !InkBotMotion.reduced)
    }

    private func process(_ files: [ArtifactRecord], preview: InkFilePage? = nil) {
        let host: UIViewController = preview ?? previewHost
        guard let services, !files.isEmpty, services.account?.id == store.account.id, host.presentedViewController == nil else { return }
        actionFailure.clear()
        guard !services.readOnlyGateway else {
            actionFailure.show(String(localized: "This gateway is read-only."), in: host,
                               identifier: "library.readOnly", tone: .warning)
            return
        }
        let agents = services is any AppServices ? services.bots.filter { !$0.hidden } : []
        let editor = InkBotFileRequest(files: files, agents: agents) { [weak self] request, agent in
            guard let self else { return String(localized: "Couldn’t Load This Chat") }
            return self.openLibraryDraft(files, request: request, agent: agent, fromEditor: true)
        }
        let page = UIHostingController(rootView: editor)
        page.sheetPresentationController?.detents = [.large()]
        host.present(page, animated: !InkBotMotion.reduced)
    }

    // Reference the original paths. A reviewable draft must never send or copy file bytes by itself.
    func openLibraryDraft(_ files: [ArtifactRecord], request: String, agent: String?, fromEditor: Bool = false) -> String? {
        let failure = String(localized: "Couldn’t Load This Chat")
        // The editor may sit above a file. Cancel returns to that exact preview;
        // committing a draft clears both modal layers in one dismissal.
        let presented = previewHost.presentedViewController
        let file = (presented as? UINavigationController)?.topViewController as? InkFilePage
        let editor = (file?.presentedViewController ?? presented) as? UIHostingController<InkBotFileRequest>
        let presenter = file?.navigationController?.presentingViewController ?? editor?.presentingViewController
        guard let services, services.account?.id == store.account.id, let navigationController = previewHost.navigationController,
              !fromEditor || (editor != nil && editor?.isBeingDismissed == false) else { return failure }
        guard !services.readOnlyGateway else { return String(localized: "This gateway is read-only.") }
        guard !files.isEmpty, files.allSatisfy({ !$0.value.pgTrim.isEmpty && !hidden.isHidden($0) }) else {
            return String(localized: "File unavailable")
        }
        guard let target = ArtifactDraftTarget.resolve(files, agent: agent, bots: services.bots) else {
            return String(localized: "Choose a bot for this chat")
        }
        let model: any ChatSessionModel
        switch target {
        case .agent(let bot):
            guard let app = services as? any AppServices else { return failure }
            model = app.chat(for: bot)
        case .source(let session):
            model = services.chat(for: session)
        }
        guard !(model is UnavailableChat), let page = makeChat(model) as? ChatViewController else { return failure }
        page.libraryDraftOnAppear = ([request] + files.map { $0.value }).filter { !$0.isEmpty }.joined(separator: "\n")
        page.hidesBottomBarWhenPushed = true
        // Install the draft behind the sheet in the same main-actor turn as the account checks.
        ChatViewController.push(page, on: navigationController, animated: !fromEditor && !InkBotMotion.reduced) { [weak self] in
            if self?.selecting == true { self?.toggleSelection() }
            if fromEditor { presenter?.dismiss(animated: !InkBotMotion.reduced) }
        }
        return nil
    }

    // Only preview bytes already obtained by an explicit open. Scrolling never downloads a document.
    private let documentPictures = NSCache<NSString, UIImage>()
    private var drawing = Set<String>()
    private var snippets: [String: String] = [:]
    private var fileSizes: [String: Int] = [:]
    private func documentPicture(_ file: ArtifactRecord) -> UIImage? {
        guard file.kind == .file, ArtifactFiles.isGatewayFile(file) else { return nil }
        let kind = MediaKinds.kind(forExtension: ArtifactFiles.fileExtension(file.value))
        guard libraryCards || kind == .image || kind == .video else { return nil }
        let id = file.id
        let key = (id + String(file.timestamp)) as NSString
        if let hit = documentPictures.object(forKey: key) { return hit }
        guard snippets[id] == nil, !drawing.contains(id) else { return nil }
        let url = ArtifactFiles.previewURL(account: store.account, record: file)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, size > 0, size < 32_000_000,
              (values.contentModificationDate ?? Date.distantPast).timeIntervalSince1970 * 1000 >= file.timestamp else { return nil }
        fileSizes[id] = size
        drawing.insert(id)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 210, height: 240),
                                                   scale: 2, representationTypes: .thumbnail)
        Task { [weak self] in
            let picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard let self else { return }
            self.drawing.remove(id)
            guard self.records[id] == file, let picture else { return }
            self.documentPictures.countLimit = 60
            self.documentPictures.setObject(picture.uiImage, forKey: key)
            self.scheduleItemReconfigure(.row(id))
        }
        return nil
    }

    private func configureLibraryCell(_ cell: InkBotLibraryCell, item: Item) {
        let record: ArtifactRecord
        var picture: UIImage?
        var waiting = false
        var failed = false
        var pinned = false
        cell.accessibilityCustomActions = nil
        switch item {
        case .row(let id), .image(let id):
            guard let source = records[id] else { return }
            record = source
            pinned = pins.isPinned(source)
            if source.kind == .image {
                switch previews.state(source) {
                case .image(let value): picture = value
                case .failed: failed = true
                case .loading: waiting = true
                }
                if !failed {
                    let width = libraryCards ? max(cell.bounds.width, 169) : 40
                    previews.request(source, pixels: width * traitCollection.displayScale)
                }
            }
            cell.accessibilityIdentifier = source.kind == .image ? "artifact-tile-\(source.label)" : "artifact-row-\(source.label)"
        default: return
        }
        let source = record.profile.map { PagesNames.botName($0, bots: services?.bots ?? []) } ?? record.sessionTitle
        let card = libraryCards
        picture = picture ?? FileListThumbnail.cached(record, account: store.account)
        picture = InkBotLibraryMetadata.preview(picture, quickLook: documentPicture(record))
        if picture != nil { waiting = false }
        let contents = InkBotLibraryItem(record: record, source: source, image: picture, grid: card,
                                          snippet: snippets[record.id],
                                          pinned: pinned, busy: waiting || openingRow == record.id, failed: failed,
                                          movePin: isPhoneLibrary && selecting && card)
        cell.contentView.clipsToBounds = true
        let inset = card ? 0 : InkBotListMetrics.inset(collectionView.bounds.width)
        if isPhoneLibrary && !card {
            SpringRowPan.identity(on: cell, leadingWidth: inset + InkBotListStyle.slot + InkBotListStyle.gap,
                                  time: nil, title: record.label.isEmpty ? record.value : record.label)
        }
        let mark = selecting
        let checked = selection.contains(record.id)
        let leading = isPhoneLibrary && mark && !card
        cell.contentConfiguration = UIHostingConfiguration {
            let indicator = Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(Font.inkBot(.title3)).foregroundStyle(checked ? Color.inkBotTint : Color.inkBotLabel2)
                .background(.background, in: Circle()).accessibilityHidden(true)
            HStack(spacing: InkBotSpacing.controlGap) {
                if leading { indicator }
                contents
            }
            .overlay(alignment: .topTrailing) {
                if mark && !leading { indicator.padding(6) }
            }
            .accessibilityAddTraits(mark && checked ? .isSelected : [])
        }.margins(.vertical, 0).margins(.horizontal, inset).minSize(width: 0)
        cell.configurationUpdateHandler = { [weak self] cell, state in
            guard let cell = cell as? InkBotLibraryCell else { return }
            let pressed = state.isHighlighted || state.isSelected
            // List mode already has its section backing. Only grid tiles own a surface.
            if card, let self, self.isPhoneLibrary, BackdropCards.on(self) {
                cell.showTileSurface(pressed: pressed)
            } else {
                cell.clearTileSurface()
                var background = UIBackgroundConfiguration.clear()
                background.backgroundColor = pressed ? InkBotPalette.cellPressed : .clear
                if card {
                    background.cornerRadius = InkBotLibraryCell.tileRadius
                    background.strokeColor = InkBotPalette.separator
                    background.strokeWidth = 1
                }
                cell.backgroundConfiguration = background
            }
        }
        cell.setNeedsUpdateConfiguration()
    }

    private func configureThumbnail(_ cell: UICollectionViewCell, _ record: ArtifactRecord) {
        let state = previews.state(record)
        // A kept picture asks too: its chat may have been read again since (it stays up while the fresh one loads).
        if case .failed = state {} else {
            let scale = traitCollection.displayScale
            let previewWidth = max(cell.bounds.width, view.bounds.width / 3)
            previews.request(record, pixels: previewWidth * scale)
        }
        let image: UIImage?
        var hosted = false
        switch state {
        case .image(let picture): image = picture
        case .failed(_, _, let elsewhere):
            image = FileListThumbnail.cached(record, account: store.account)
            hosted = elsewhere
        case .loading: image = FileListThumbnail.cached(record, account: store.account)
        }
        let rounded = filter == nil || isGrid
        let pinned = pins.isPinned(record)
        cell.contentConfiguration = UIHostingConfiguration {
            ArtifactThumbnailView(record: record, image: image, hosted: hosted, rounded: rounded, pinned: pinned)
        }.margins(.all, 0)
        cell.accessibilityIdentifier = "artifact-tile-\(record.label)"
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = (hosted ? String(localized: "\(record.label), on another site, \(store.displayTitle(record))") : String(localized: "\(record.label), \(store.displayTitle(record))"))
            + (pinned ? String(localized: ", pinned") : "")
        cell.accessibilityTraits = .button
        #if targetEnvironment(macCatalyst)
        MacHover.ownsHover(cell) { _ in }   // ArtifactThumbnailView paints its own clipped hover via inkBotPointerFill
        cell.backgroundConfiguration = .clear()
        #endif
    }

    private func configureRow(_ cell: UICollectionViewListCell, _ record: ArtifactRecord, missing: Bool) {
        let subtitle = ArtifactListWords.subtitle(sessionTitle: store.displayTitle(record), timestamp: record.timestamp)
        let busy = openingRow == record.id
        let pinned = !missing && pins.isPinned(record)
        let card = isGrid && !missing
        let edge = ArtifactListWords.parts(sessionTitle: store.displayTitle(record), timestamp: record.timestamp)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let leading = Self.gridInset + Density.ios(36, 30) + InkBotListStyle.gap
            SpringRowPan.identity(on: cell, leadingWidth: leading, time: edge.when,
                                  title: record.label.isEmpty ? record.value : record.label)
        }
        let picture = missing ? nil : FileListThumbnail.cached(record, account: store.account)
        cell.contentConfiguration = UIHostingConfiguration {
            ArtifactRowView(record: record, subtitle: subtitle, busy: busy, missing: missing, picture: picture, pinned: pinned, card: card,
                            edge: edge) { [weak self, weak cell] in
                self?.menu(for: record, missing: missing, anchor: cell) ?? UIMenu(children: [])
            }
        }.inkBotMargins().margins(.all, 0)
        cell.accessibilityIdentifier = "artifact-row-\(record.label)"
        cell.configurationUpdateHandler = { cell, state in
            #if targetEnvironment(macCatalyst)
            if card {
                // [mac-tools] A card of the grid: the open file's wears the list's mark, a press its grey.
                var background = UIBackgroundConfiguration.clear()
                background.cornerRadius = InkBotShape.radius(10, .card)
                background.backgroundColor = InkBotPalette.card
                // Where the card is the page's colour (the Desktop Look, the iOS look in light) an outline is its edge.
                background.strokeColor = Self.cardEdge
                background.strokeWidth = 1
                if let mark = MacSelection.fill(selected: state.isSelected, pressed: state.isHighlighted, in: .list) {
                    // [Mac UI check 2026-11-13] The open file's card is the list's soft mark on its own edge: the tint
                    // ring it also wore read heavy beside every other selection.
                    background.backgroundColor = state.isSelected ? mark : InkBotPalette.cellPressed
                }
                cell.backgroundConfiguration = background
                return
            }
            if DeviceWord.isMac { cell.backgroundConfiguration = MacListFocus.background(cell, state); return }   // [mac] Stress test 2026-10-28 #54
            #endif
            if Theme.isDesktop { cell.backgroundConfiguration = DesktopLayout.rowBackground(state); return }
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = state.isHighlighted || state.isSelected ? InkBotPalette.cellPressed : .clear
            cell.backgroundConfiguration = background
        }
    }

    // MARK: Reload

    private var reloadPending = false
    private var pendingItemReconfigures: Set<Item> = []
    private var itemReconfigurePending = false

    private func scheduleItemReconfigure(_ item: Item) {
        pendingItemReconfigures.insert(item)
        guard !itemReconfigurePending else { return }
        itemReconfigurePending = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.itemReconfigurePending = false
                let pending = self.pendingItemReconfigures
                self.pendingItemReconfigures.removeAll(keepingCapacity: true)
                guard !pending.isEmpty, self.dataSource != nil else { return }
                var snapshot = self.dataSource.snapshot()
                let present = pending.filter { snapshot.indexOfItem($0) != nil }
                guard !present.isEmpty else { return }
                snapshot.reconfigureItems(Array(present))
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
        }
    }

    private func setNeedsReload() {
        guard isViewLoaded, !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            self.reload(animated: false)
        }
    }

    private func previewUpdated(_ id: String) {
        guard let record = records[id] else { return }
        if case .failed(_, let missing, _) = previews.state(record), missing, record.kind == .image {
            store.dropGone(id)
            return
        }
        // Keep even small images if the user explicitly pinned them.
        if !pins.isPinned(record) && previews.isTiny(record) { setNeedsReload(); return }
        guard dataSource != nil else { return }
        scheduleItemReconfigure(.image(id))
    }

    private func matches(_ record: ArtifactRecord) -> Bool {
        let words = query.pgTrim.lowercased()
        guard !words.isEmpty else { return true }
        return [record.label, record.value, record.sessionTitle, store.displayTitle(record)].contains { $0.lowercased().contains(words) }
    }

    /// Reuse the library record for collections and previews. Pins from older chats
    /// can still open from their saved paths when they are outside the recent index.
    private func visiblePins() -> [ArtifactRecord] {
        let words = query.pgTrim.lowercased()
        let indexed = Dictionary(store.artifacts.map { (ArtifactPin.key(profile: $0.profile, value: $0.value), $0) },
                                 uniquingKeysWith: { first, _ in first })
        return hidden.visible(pins.pins).compactMap { pin in
            guard store.scope == PagesScope.all || pin.profile == store.scope else { return nil }
            let record = indexed[pin.id] ?? pin.record
            guard words.isEmpty || pin.name.lowercased().contains(words) || matches(record) else { return nil }
            return record
        }
    }

    private func nextPhonePosition() -> InkBotListHistory<Category, Item>.Place? {
        guard isPhoneLibrary else { return nil }
        return history.move(to: category, scope: store.scope, query: query.pgTrim) {
            let depth = max(0, collectionView.contentOffset.y + collectionView.adjustedContentInset.top)
            for path in collectionView.indexPathsForVisibleItems.sorted() {
                guard let item = dataSource.itemIdentifier(for: path),
                      let frame = collectionView.layoutAttributesForItem(at: path)?.frame, frame.maxY > depth else { continue }
                switch item {
                case .row, .image: return .init(depth: depth, anchor: (item, frame.minY - depth), limit: fileLimit)
                default: continue
                }
            }
            return .init(depth: depth, limit: fileLimit)
        }
    }

    func reload(animated: Bool, resetPhoneSelection: Bool = false) {
        guard isViewLoaded else { return }
        let scopeChanged = isPhoneLibrary && history.scope != nil && history.scope != store.scope
        let resetPhoneSelection = resetPhoneSelection || scopeChanged
        let position = nextPhonePosition()
        if let position { fileLimit = position.limit ?? 100 }
        syncLibraryPageHeader()
        let all = store.artifacts.filter(matches)
        records = Dictionary(store.artifacts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // [pins] A pinned file a newer chat named again: the pin's Show in Chat goes there.
        pins.follow(store.artifacts)
        let pinKeys = Set(pins.pins.map(\.id))
        let flipped = pinKeys.symmetricDifference(lastPinKeys)
        func pinFlipped(_ id: String) -> Bool {
            guard !flipped.isEmpty, let record = records[id] else { return false }
            return flipped.contains(ArtifactPin.key(profile: record.profile, value: record.value))
        }
        let images = all.filter { $0.kind == .image && !previews.isTiny($0) }
        let rows = all.filter { $0.kind != .image && (filter == nil || $0.kind == filter) }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let phoneLibrary = isPhoneLibrary
        let libraryFilterNeeded = !phoneLibrary || currentScope != PagesScope.all || !Category.phoneTabs.contains(category)
        if barFilter == nil, libraryFilterNeeded {
            snapshot.appendSections([.filter])
            snapshot.appendItems([.filter], toSection: .filter)
        } else if barFilter != nil {
            barFilter?.select([nil, .image, .file, .link].firstIndex(of: filter) ?? 0)
        }
        let pinned = isInkBotLibrary && !pins.pins.isEmpty ? visiblePins().filter { inCategory($0) } : []
        for record in pinned { records[record.id] = record }
        var shownCount = 0
        // Audit 863 (08b-12): the count under the list is of the artifacts it lists (pins aside), of the segment's kind.
        var listedCount = 0
        if isInkBotLibrary {
            // A pinned item belongs to one section only, including in search and grid view.
            let topIDs = Set(pinned.map(\.id))
            let visible = all.filter { !topIDs.contains($0.id) && inCategory($0) && !previews.isTiny($0) }
            visibleImages = (pinned + visible).filter { $0.kind == .image }
            if !pinned.isEmpty {
                snapshot.appendSections([.library])
                snapshot.appendItems(pinned.map { $0.kind == .image ? .image($0.id) : .row($0.id) }, toSection: .library)
            }
            if isPhoneLibrary {
                if !visible.isEmpty {
                    let recent = visible.sorted { $0.timestamp > $1.timestamp }.prefix(fileLimit)
                    snapshot.appendSections([.libraryRecent])
                    snapshot.appendItems(recent.map { $0.kind == .image ? .image($0.id) : .row($0.id) },
                                         toSection: .libraryRecent)
                }
            } else {
                for (name, items) in librarySections(Array(visible.prefix(fileLimit))) {
                    snapshot.appendSections([.day(name)])
                    snapshot.appendItems(items, toSection: .day(name))
                }
            }
            if visible.count > fileLimit {
                snapshot.appendSections([.more])
                snapshot.appendItems([.loadMore], toSection: .more)
            }
            shownCount = visible.count + pinned.count
            listedCount = shownCount
        } else if filter == nil || filter == .image {
            let grid = filter == nil ? Array(images.prefix(24)) : images
            visibleImages = filter == nil ? images : images
            if !grid.isEmpty {
                snapshot.appendSections([.images])
                snapshot.appendItems(grid.map { .image($0.id) }, toSection: .images)
            }
            if filter == nil && images.count > 24 {
                snapshot.appendSections([.showAllImages])
                snapshot.appendItems([.showAllImages(images.count)], toSection: .showAllImages)
            }
            shownCount += images.count
            listedCount += images.count
        } else {
            visibleImages = []
        }
        if !isInkBotLibrary && filter != .image {
            let limited = Array(rows.prefix(fileLimit))
            for group in ArtifactListWords.days(limited) {
                snapshot.appendSections([.day(group.day)])
                snapshot.appendItems(group.items.map { .row($0.id) }, toSection: .day(group.day))
            }
            if rows.count > fileLimit {
                snapshot.appendSections([.more])
                snapshot.appendItems([.loadMore], toSection: .more)
            }
            shownCount += rows.count
            listedCount += rows.count
        }
        let kindTotal = filter.map { kind in store.artifacts.count { $0.kind == kind } } ?? store.artifacts.count
        if !isInkBotLibrary, rows.count <= fileLimit || filter == .image, let count = countText(shown: listedCount, total: kindTotal), listedCount > 0 {
            snapshot.appendSections([.count])
            snapshot.appendItems([.count(count)], toSection: .count)
        }
        let view = ArtifactIndex.view(loaded: store.loaded, visible: shownCount,
                                      refreshing: store.refreshing, error: store.loadError)
        skeleton.update(waiting: view == .loading)
        slowClock.update(loading: view == .loading)
        if view != .list {
            snapshot.appendSections([.state])
            if view == .loading {
                if skeleton.isShown { snapshot.appendItems([.skeleton(slowClock.slow ? 1 : 0)], toSection: .state) }
            } else {
                snapshot.appendItems([.state], toSection: .state)
            }
        }
        let previousSelection = selection
        if resetPhoneSelection || (!pins.isFull && actionFailure.identifier == "library.pin.limit") {
            actionFailure.clear()
        }
        if !store.refreshing, let issue = refreshIssue {
            refreshIssue = nil
            if !actionFailure.isShowing, viewIfLoaded?.window != nil, isCurrentLibrary, shownCount > 0 {
                actionFailure.show(issue, in: self, identifier: "library.refresh.failure", tone: .warning) { [weak self] in
                    guard let self, self.isCurrentLibrary else { return }
                    self.store.refresh(explicit: true)
                }
            }
        }
        if phoneLibrary && selecting {
            let ids = selectableIDs(in: snapshot)
            if resetPhoneSelection || sweep?.baseline.order != ids { sweep = nil }
            selection = resetPhoneSelection ? [] : selection.intersection(ids)
            if previousSelection != selection {
                actionFailure.clear()
                cancelSharing()
            }
        }
        let selectionChanged = previousSelection.symmetricDifference(selection)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter {
            if case .state = $0 { return true }
            if case .filter = $0 { return true }
            if case .row(let id) = $0 { return id == openingRow || id == lastOpeningRow || pinFlipped(id) || selectionChanged.contains(id) }
            if case .image(let id) = $0 { return thumbnailsRounded != (filter == nil || isGrid) || pinFlipped(id) || selectionChanged.contains(id) }
            return false
        })
        lastPinKeys = pinKeys
        lastOpeningRow = openingRow
        thumbnailsRounded = filter == nil || isGrid
        dataSource.apply(snapshot, animatingDifferences: position == nil && animated && !InkBotMotion.reduced)
        position?.restore(in: collectionView) { item in
            guard let path = dataSource.indexPath(for: item) else { return nil }
            return collectionView.layoutAttributesForItem(at: path)?.frame
        }
        updateSelectionControls()
        refreshCountedHeads()
        restoreMark()
        // UX study #89: the empty or can't-load state is a cell here; the iPad placeholder beside hears when it comes or goes.
        // Mac polish #115: loading counts too (its placeholder rows are nothing to choose), so the pane stays blank.
        let empty = view != .list
        listShowsState = snapshot.itemIdentifiers.contains { if case .state = $0 { return true } else { return false } }
        if empty != paneListIsEmpty {
            paneListIsEmpty = empty
            NotificationCenter.default.post(name: DetailPlaceholderViewController.listStateChanged, object: self)
        }
        updateBarItems()
        if !store.refreshing { pull.finishCurrent() }
    }

    private var lastOpeningRow: String?
    private var lastPinKeys: Set<String> = []
    /// UX study #89: the list shows its empty or can't-load state (`PaneListEmptiness`).
    private(set) var paneListIsEmpty = false
    /// The empty or can't-load state is what the list shows (not while it reads): the Mac's bar drops Filter and Search
    /// only then, so they don't leave and pop back in on every first open (Mac polish #115).
    private var listShowsState = false
    private var thumbnailsRounded = true

    private let pull = ListPullCycle()

    private func stateConfiguration() -> UIContentConfiguration {
        let view = ArtifactIndex.view(loaded: store.loaded, visible: 0, refreshing: store.refreshing, error: store.loadError)
        if view == .error, let reason = store.loadError {
            var config = PageStates.error(title: String(localized: "Couldn’t Load Artifacts"), reason: reason) { [weak self] in self?.store.refresh(explicit: true) }
            config.directionalLayoutMargins = stateMargins(for: config)
            return config
        }
        let words = query.pgTrim
        let current = currentScope
        let bot = current == PagesScope.all ? nil : PagesNames.botName(current, bots: services?.bots ?? [])
        let text = ArtifactListWords.empty(filter: filter, bot: bot, query: words)
        if isInkBotLibrary {
            var config = UIContentUnavailableConfiguration.empty()
            if !words.isEmpty { config.text = String(localized: "No Results") }
            else if filter == nil && !libraryFilterSummary.isEmpty { config.text = String(localized: "No Results") }
            else if filter == nil && bot == nil { config.text = String(localized: "No Library Items") }
            else { config.text = text.title }
            config.image = UIImage(systemName: words.isEmpty ? "folder" : "magnifyingglass")
            config.secondaryText = !libraryFilterSummary.isEmpty || !words.isEmpty ? String(localized: "Try a different category or search.") :
                String(localized: "Files and links from your conversations will appear here.")
            config.textProperties.font = InkBotFont.preferred(.callout)
            config.textProperties.color = InkBotPalette.label2
            config.directionalLayoutMargins = stateMargins(for: config)
            return config
        }
        var config = words.isEmpty ? UIContentUnavailableConfiguration.empty().inkBotScaled() : UIContentUnavailableConfiguration.search().inkBotScaled()
        if words.isEmpty { config.image = UIImage(systemName: "photo.on.rectangle") }
        config.text = text.title
        config.secondaryText = text.description
        config.directionalLayoutMargins = stateMargins(for: config)
        return config
    }

    /// The state cell's margins. [mac] Stress test 2026-10-28 #9: the state is a cell under the segments, so it stood at
    /// the top while Jobs' and every other list's sat in the middle. On the Mac its top margin brings its content (about
    /// `estimate` tall) to `MacInset.emptyLift` above the middle of the visible list, as the others are.
    /// [mac] Stress test 2026-10-28 round 7: the title, not the whole state, `MacInset.emptyLift` above the middle, so it
    /// is level with the detail placeholder's title beside it (`MacEmptyTitle`); the state's height was a guess.
    private func stateMargins(for config: UIContentUnavailableConfiguration) -> NSDirectionalEdgeInsets {
        var margins = NSDirectionalEdgeInsets(top: dp(40), leading: dp(24), bottom: dp(40), trailing: dp(24))
        guard DeviceWord.isMac, let collectionView, collectionView.bounds.height > 0 else { return margins }
        // [mac-ten] Owner 2026-11-11 ("weird UI issues"): in a wide window the line under "No Artifacts in Recent
        // Chats" ran 900 pt across the page as one line. It wraps at a readable measure, as the pane's own states do.
        let side = max(24, ((collectionView.bounds.width - MacInset.emptyMeasure) / 2).rounded(.down))
        margins.leading = side
        margins.trailing = side
        let visible = collectionView.bounds.height - collectionView.adjustedContentInset.top - collectionView.adjustedContentInset.bottom
        // The segments' row over it: where the list last laid the state out, else about its height.
        let laid = dataSource?.indexPath(for: .state).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame.minY }
        let above = laid.map { max(0, $0) } ?? InkBotFont.scaled(52)
        let parts = MacEmptyTitle.parts(config, width: collectionView.bounds.width - margins.leading - margins.trailing)
        margins.top = max(40, visible / 2 - MacInset.emptyLift - above - parts.above - parts.title / 2)
        let whole = parts.above + parts.title + parts.below
        margins.top = max(40, min(margins.top, (visible - whole) / 2 - above))
        stateMarginsSize = collectionView.bounds.size
        return margins
    }
    /// Recalculate the empty state margins when a split pane changes size.
    private var stateMarginsSize: CGSize = .zero

    private func setSelectionTabBar(hidden: Bool) {
        guard let tabs = tabBarController else { return }
        if hidden {
            guard !tabs.isTabBarHidden else { return }
            hidTabBar = true
        } else {
            guard hidTabBar else { return }
            hidTabBar = false
        }
        tabs.setTabBarHidden(hidden, animated: false)
    }

    private func installSelectionControls() {
        layoutButton.accessibilityIdentifier = "inkbot.library.layout"
        layoutButton.tintColor = InkBotPalette.label
        layoutButton.addAction(UIAction { [weak self] _ in self?.toggleLibraryLayout() }, for: .touchUpInside)
        libraryHeader?.installPageAction(layoutButton)

        let cancel = UIButton(type: .system)
        cancel.setTitle(String(localized: "Cancel"), for: .normal)
        cancel.accessibilityIdentifier = "library.cancelSelection"
        cancel.addAction(UIAction { [weak self] _ in self?.toggleSelection() }, for: .touchUpInside)
        cancel.contentHorizontalAlignment = .trailing
        selectAllButton.accessibilityIdentifier = "library.selectAll"
        selectAllButton.contentHorizontalAlignment = .leading
        selectAllButton.addAction(UIAction { [weak self] _ in self?.toggleSelectAll() }, for: .touchUpInside)
        selectionCount.font = InkBotFont.preferred(.headline)
        selectionCount.textAlignment = .center
        selectionCount.accessibilityIdentifier = "library.selectionCount"
        selectionCount.accessibilityTraits = .header
        selectionTop.distribution = .fillEqually
        for control in [selectAllButton, selectionCount, cancel] as [UIView] {
            let label = (control as? UIButton)?.titleLabel ?? selectionCount
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.adjustsFontForContentSizeCategory = true
            selectionTop.addArrangedSubview(control)
        }
        libraryPageHeader.addSubview(selectionTop)

        batchButtons.distribution = .fillEqually
        func add(_ button: UIButton, _ id: String, _ title: String, _ symbol: String) {
            var config = UIButton.Configuration.plain()
            config.image = InkGlyph.barImage(symbol, size: 22)
            config.imagePlacement = .top
            config.titleLineBreakMode = .byWordWrapping
            config.titleAlignment = .center
            config.imagePadding = 4
            config.contentInsets = .init(top: 4, leading: 2, bottom: 4, trailing: 2)
            config.title = title
            config.titleTextAttributesTransformer = .init { incoming in
                var attributes = incoming
                attributes.font = InkBotFont.preferred(.caption1)
                return attributes
            }
            button.configuration = config
            button.accessibilityIdentifier = id
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.accessibilityLabel = title
            batchButtons.addArrangedSubview(button)
        }
        add(shareButton, "library.share", String(localized: "Share"), "square.and.arrow.up")
        shareButton.addAction(UIAction { [weak self] _ in self?.shareSelection() }, for: .touchUpInside)
        add(draftButton, "library.analyze", String(localized: "Send to Assistant"), "bubble.left.and.text.bubble.right")
        draftButton.addAction(UIAction { [weak self] _ in self?.processSelection() }, for: .touchUpInside)
        let more = UIButton(type: .system)
        add(more, "library.more", String(localized: "More"), isPhoneLibrary ? "ellipsis" : "ellipsis.circle")
        more.menu = UIMenu(children: [UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self, let files = self.batchFiles else { return }
            UIPasteboard.general.string = files.map(\.value).joined(separator: "\n")
            InkBotToast.copied(in: self)
        }])
        more.showsMenuAsPrimaryAction = true
        let delete = UIButton(type: .system)
        add(delete, "library.delete", String(localized: "Delete"), "trash")
        delete.tintColor = InkBotPalette.red
        delete.addAction(UIAction { [weak self] _ in self?.removeSelection() }, for: .touchUpInside)
        selectionBottom.contentView.addSubview(batchButtons)
        view.addSubview(selectionBottom)
    }

    private func layoutSelectionBottom() {
        let safe = view.safeAreaInsets
        // Reserve a second line only when an action cannot fit its column.
        let font = InkBotFont.preferred(.caption1, compatibleWith: traitCollection)
        let column = (view.bounds.width - safe.left - safe.right) / CGFloat(max(1, batchButtons.arrangedSubviews.count))
        let wraps = selecting && batchButtons.arrangedSubviews.contains { control in
            let text = (control.accessibilityLabel ?? "") as NSString
            return ceil(text.size(withAttributes: [.font: font]).width) + InkBotSpace.s8 > column
        }
        let height: CGFloat = selecting ? max(60, ceil(font.lineHeight) * (wraps ? 2 : 1) + 40) : 0
        let bottom = safe.bottom + height
        selectionBottom.frame = CGRect(x: 0, y: view.bounds.maxY - bottom, width: view.bounds.width, height: bottom)
        batchButtons.frame = CGRect(x: safe.left, y: 0, width: max(0, view.bounds.width - safe.left - safe.right), height: height)
        actionFailure.layout(list: collectionView, above: height)
    }

    private func updateSelectionControls() {
        guard isPhoneLibrary, selecting else { return }
        let current = ArtifactLibrarySelection(loaded: selectableIDs, marked: selection)
        selectAllButton.setTitle(current.allSelected ? String(localized: "Deselect All") : String(localized: "Select All"), for: .normal)
        selectAllButton.isEnabled = !current.order.isEmpty
        let count = current.selected.count
        selectionCount.text = count == 0 ? String(localized: "Select Items")
            : String(localized: "inkbot.iphone.library.selection-count", defaultValue: "\(count) Selected")
        let enabled = count > 0 && isCurrentLibrary && sharing == nil
        for case let button as UIButton in batchButtons.arrangedSubviews { button.isEnabled = enabled }
        draftButton.isEnabled = enabled && canProcessLibrarySelection
        shareButton.configuration?.showsActivityIndicator = sharing != nil
    }

    /// [library-header] The phone Library's fixed heading and category segments, pinned under the bar as Bots' are:
    /// the list scrolls under them, starting one gap (`BackdropCards.topGap`) below the segments.
    private func installLibraryPageHeader() {
        guard isPhoneLibrary, !libraryPageHeaderInstalled else { return }
        libraryPageHeaderInstalled = true
        libraryPageHeader.backgroundColor = InkBotPalette.panePage
        libraryPageHeader.accessibilityIdentifier = "inkbot.library.pageHeader"
        installSelectionControls()
        librarySegments.control.accessibilityIdentifier = "inkbot.library.categories"
        librarySegments.control.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let index = self.librarySegments.control.selectedSegmentIndex
            guard Category.phoneTabs.indices.contains(index) else { return }
            self.chooseCategory(Category.phoneTabs[index])
        }, for: .valueChanged)
        libraryPageHeader.addSubview(librarySegments)
        view.addSubview(libraryPageHeader)
        pageBackdrop?.clear(libraryPageHeader)
        ListBarAppearance.clipListBelowFixedHeader(collectionView)
        collectionView.contentInset.top = BackdropCards.topGap
        syncLibraryPageHeader()
    }

    private func syncLibraryPageHeader() {
        guard libraryPageHeaderInstalled else { return }
        layoutButton.isHidden = selecting
        let layoutImage = InkGlyph.barImage(libraryCards ? "list.bullet" : "rectangle.grid.2x2")
        layoutButton.setImage(layoutImage, for: .normal)
        layoutButton.accessibilityLabel = libraryCards ? String(localized: "library.display.list", defaultValue: "List") : String(localized: "Grid")
        selectionTop.isHidden = !selecting
        selectionBottom.isHidden = !selecting
        let tabs = Category.phoneTabs
        let index = tabs.firstIndex(of: category) ?? UISegmentedControl.noSegment
        librarySegments.display(tabs.map(\.title), selected: index)
    }

    private func layoutLibraryPageHeader() {
        guard isPhoneLibrary, libraryPageHeaderInstalled else { return }
        guard let layout = InkBotCategoryLayout(host: self, header: selecting ? nil : libraryHeader) else { return }
        layout.layout(segments: librarySegments, selection: selecting ? selectionTop : nil)
        layout.place(libraryPageHeader, in: self, height: librarySegments.frame.maxY)
        layoutSelectionBottom()
    }

    /// [duo] Keeps the collection inside the side safe area (clear of the Duo's 84 pt vertical status/bar column);
    /// zero on every other iPhone, iPad and Mac.
    private func layoutCollectionView() {
        guard let collectionView else { return }
        let safe = view.safeAreaInsets
        let host = collectionView.superview ?? view!
        let target = view.convert(view.bounds.inset(by: UIEdgeInsets(top: 0, left: safe.left, bottom: 0, right: safe.right)), to: host)
        guard target.width > 0, target.height > 0 else { return }
        let widthChanged = abs(collectionView.frame.width - target.width) > 0.5
        if collectionView.frame != target {
            collectionView.frame = target
            if widthChanged { collectionView.collectionViewLayout.invalidateLayout() }
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutLibraryPageHeader()
        layoutCollectionView()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        libraryHeader?.layout()
        layoutLibraryPageHeader()
        layoutCollectionView()
        if !isPhoneLibrary, let collectionView { actionFailure.layout(list: collectionView) }
        if barFilterHost, dataSource != nil { placeBarFilter() }
        // [mac] Stress test 2026-10-28 #9: the window grew or shrank under an empty state; centre it again.
        guard DeviceWord.isMac, let collectionView, let dataSource,
              abs(collectionView.bounds.height - stateMarginsSize.height) > 1
                || abs(collectionView.bounds.width - stateMarginsSize.width) > 1 else { return }
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(.state) else { return }
        stateMarginsSize = collectionView.bounds.size
        snapshot.reconfigureItems([.state])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func countText(shown: Int, total: Int) -> String? {
        // Owner 2026-11-17 (Mac calls Q5): no count line under the list on the Mac ("14 items"); the headings count
        // (`countedHead`). The iPhone and iPad keep theirs.
        guard total > 0, !DeviceWord.isMac else { return nil }
        if query.isEmpty { return total == 1 ? String(localized: "1 item") : String(localized: "\(total) items") }
        return total == 1 ? String(localized: "\(shown) of \(total) item") : String(localized: "\(shown) of \(total) items")
    }

    /// Owner 2026-11-17 (Mac calls Q5): with the count line under the list gone, the Mac's Images and day headings
    /// say how many they hold, as Jobs' do ("Today 10": the name, then the count in the heads' count ink; the Desktop
    /// Look's "TODAY · 10"). Nil for any other heading, and on the iPhone and iPad.
    private func countedHead(_ section: Section) -> NSAttributedString? {
        guard DeviceWord.isMac else { return nil }
        let name: String, count: Int
        switch section {
        case .images: name = String(localized: "Images"); count = visibleImages.count
        case .day(let day): name = day; count = dataSource.snapshot().numberOfItems(inSection: section)
        default: return nil
        }
        guard count > 0 else { return nil }
        if Theme.isDesktop {
            return NSAttributedString(string: DesktopLayout.labelText("\(name) · \(count)"), attributes: DesktopLayout.labelAttributes())
        }
        let head = NSMutableAttributedString(string: name, attributes: [.font: MacType.sectionHeader, .foregroundColor: InkBotPalette.label2])
        head.append(NSAttributedString(string: " \(count)", attributes: [.font: InkBotFont.preferred(.subheadline),
                                                                         .foregroundColor: InkBotPalette.headCount()]))
        return head
    }

    /// The headings' counts follow the list: a snapshot never reconfigures its headers.
    private func refreshCountedHeads() {
        guard DeviceWord.isMac else { return }
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path)
                    as? UICollectionViewListCell,
                  let section = dataSource.sectionIdentifier(for: path.section), let head = countedHead(section),
                  var content = header.contentConfiguration as? UIListContentConfiguration,
                  content.attributedText != head else { continue }
            content.attributedText = head
            header.contentConfiguration = content
        }
    }

    private func pulled() {
        actionFailure.clear()
        refreshIssue = nil
        _ = pull.begin(collectionView, timeout: 15)
        previews.clearFailures()
        store.refresh(explicit: true)
        if !store.refreshing { pull.finishCurrent() }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        searchCapsule?.updateSearchState()   // [morepages]
        guard text != query else { return }
        query = text
        reload(animated: false, resetPhoneSelection: true)
    }

    /// Picks a segment (All when nil).
    func select(filter next: ArtifactRecord.Kind?) {
        filter = next
        if !isPhoneLibrary { fileLimit = 100 }
        reload(animated: false, resetPhoneSelection: true)
    }

    // MARK: Selection

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        return opens(dataSource.itemIdentifier(for: indexPath))
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard DeviceWord.isMac else { return true }
        return self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    /// Whether an item does something when chosen (a picture, row or link; not the empty state or a count).
    private func opens(_ item: Item?) -> Bool {
        switch item {
        case .image?, .row?, .showAllImages?: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        let item = dataSource.itemIdentifier(for: indexPath)
        return opens(item)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: !isGrid)
        if selecting {
            switch dataSource.itemIdentifier(for: indexPath) {
            case .row(let id)?, .image(let id)?:
                if !selection.insert(id).inserted { selection.remove(id) }
                listSelectionChanged(changed: [id])
                return
            default: break
            }
        }
        if isGrid { restoreMark() }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .image(let id)?: if let record = records[id] { openImage(record) }
        case .row(let id)?: if let record = records[id] { open(record) }
        case .showAllImages?:
            PagesHaptics.selection()
            filter = .image
            reload(animated: false)
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        default: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // Drop offscreen preview requests so visible images load first.
        if case .image(let id)? = dataSource.itemIdentifier(for: indexPath) { previews.drop(id) }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if case .loadMore? = dataSource.itemIdentifier(for: indexPath) {
            fileLimit += 100
            DispatchQueue.main.async { [weak self] in self?.reload(animated: false) }
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first else { return nil }
        let cell = collectionView.cellForItem(at: path)   // [mac-audit] what Share…'s popover points at
        let record: ArtifactRecord?, missing: Bool
        switch dataSource.itemIdentifier(for: path) {
        case .image(let id)?, .row(let id)?: record = records[id]; missing = false
        default: return nil
        }
        guard let record else { return nil }
        if isPhoneLibrary && selecting {
            let current = ArtifactLibrarySelection(loaded: selectableIDs, marked: selection)
            // Never add the pressed item, or fall through to a single-item action.
            guard indexPaths.allSatisfy({ path in
                switch dataSource.itemIdentifier(for: path) {
                case .row(let id)?, .image(let id)?: current.selected.contains(id)
                default: false
                }
            }), canProcessLibrarySelection else { return nil }
            let expected = Set(current.selected)
            return UIContextMenuConfiguration(identifier: record.id as NSString, previewProvider: nil) { [weak self] _ in
                let analyze = UIAction(title: String(localized: "Continue with Agent"), image: UIImage(systemName: "sparkles")) { [weak self] _ in
                    self?.processSelection(expected: expected)
                }
                analyze.accessibilityIdentifier = "library.analyzeSelectionMenu"
                return UIMenu(children: [analyze])
            }
        }
        return UIContextMenuConfiguration(identifier: record.id as NSString, previewProvider: nil) { [weak self, weak cell] _ in
            self?.menu(for: record, missing: missing, anchor: cell)
        }
    }

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .row(let id)?, .image(let id)?:
            guard let record = records[id], let out = dragOutProvider(record) else { return [] }
            AppLog.trace("pages", "artifact drag started")
            return [UIDragItem(itemProvider: out)]
        default:
            return []
        }
    }

    /// [mac-audit] What a dragged artifact hands the drop: a gateway file (downloaded as Share… downloads it), a link or
    /// a picture on another site as its URL. Nil on the phone and for an inline (data:) picture.
    private func dragOutProvider(_ record: ArtifactRecord) -> NSItemProvider? {
        guard FileSaver.offered else { return nil }
        if record.kind == .link || ArtifactFiles.isHosted(record) {
            guard let url = URL(string: record.value) else { return nil }
            return NSItemProvider(object: url as NSURL)
        }
        guard ArtifactFiles.isGatewayFile(record), let account = services?.account else { return nil }
        let client = store.client
        return FileSaver.dragProvider(name: record.label.isEmpty ? "file" : record.label) {
            let data = try await ArtifactFiles.download(client, record)
            let url = ArtifactFiles.previewURL(account: account, record: record)
            try await ArtifactFiles.save(data, to: url)
            return url
        }
    }

    /// Anchor Share to the selected item when presented in a popover.
    func menu(for record: ArtifactRecord, missing: Bool, anchor: UIView? = nil) -> UIMenu {
        let open = UIAction(title: String(localized: "Open"), image: UIImage(systemName: Self.openSymbol(record))) { [weak self] _ in self?.open(record) }
        let chat = UIAction(title: librarySourceChatTitle, image: UIImage(systemName: "bubble.left")) { [weak self] _ in self?.showInChat(record) }
        var conversation = isInkBotLibrary ? libraryActions(record, missing: missing) : []
        if !record.sessionId.isEmpty { conversation.append(chat) }
        var file: [UIMenuElement] = [open]
        if !missing {
            if !isInkBotLibrary {
                file.append(UIAction(title: String(localized: "Share…"), image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak anchor] _ in
                    self?.share(record, from: nil, anchor: anchor)
                })
            }
            if let save = saveAction(record, anchor: anchor) { file.append(save) }
        }
        if !isInkBotLibrary || record.kind == .link {
            file.append(copyAction(record.kind == .link, value: record.value))
        }
        if !missing {   // [pins]
            file.append(PinActions.action(pinned: pins.isPinned(record)) { [weak self] in
                guard let self else { return }
                PinActions.toggle(record, pins: self.pins, from: self)
            })
        }
        let sections = isInkBotLibrary ? [conversation, file] : [file, conversation]
        var groups = sections.filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) }
        // Owner 2026-11-02: junk goes for good (every chat that names it). [safer-deletes] After a question.
        groups.append(UIMenu(options: .displayInline, children: [PinActions.removeAction { [weak self, weak anchor] in
            self?.confirmRemove(record, source: anchor)
        }]))
        // [morepages] The "×3" badge in words for sighted users too.
        return UIMenu(title: record.repeatSpoken ?? "", children: groups)
    }

    /// [mac-audit] Open's glyph: a page's Safari, anything else the open-in arrow (the pin menu's).
    private static func openSymbol(_ record: ArtifactRecord) -> String {
        HTMLPageSheet.opens(name: record.label) || HTMLPageSheet.opens(name: record.value) ? "safari" : "arrow.up.right.square"
    }

    private func copyAction(_ link: Bool, value: String) -> UIAction {
        UIAction(title: link ? String(localized: "Copy Link") : String(localized: "Copy Path"), image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            UIPasteboard.general.string = value
            PagesHaptics.success()
            if let self { InkBotToast.copied(in: self) }
        }
    }

    /// [mac-audit] Owner 2026-11-02 (Mac audit J1): Save As… for a file on the bot's computer, on the Mac (nil for a link,
    /// a picture on another site, or an inline one).
    private func saveAction(_ record: ArtifactRecord, anchor: UIView?) -> UIAction? {
        guard FileSaver.offered, record.kind != .link, ArtifactFiles.isGatewayFile(record) else { return nil }
        return FileSaver.action { [weak self] in self?.fetchGatewayFile(record, presenter: nil, verb: String(localized: "Save")) { url, host in FileSaver.present(url, from: host) } }
    }

    func showInChat(_ record: ArtifactRecord) {
        guard isCurrentLibrary, let session = ArtifactDraftTarget.sourceChat([record]) else { return }
        if let showInChatOverride { showInChatOverride(record); return }
        pushSourceChat(session, animated: !InkBotMotion.reduced)
    }

    /// Stage the chat under its preview before dismissal, without a second push animation.
    func stageSourceChat(_ record: ArtifactRecord) -> Bool {
        guard InkFilePage.enabled, isCurrentLibrary, showInChatOverride == nil,
              let session = ArtifactDraftTarget.sourceChat([record]),
              let navigation = navigationController, navigation.topViewController === self,
              navigation.transitionCoordinator == nil, services != nil else { return false }
        pushSourceChat(session, animated: false)
        return navigation.topViewController !== self
    }

    private func pushSourceChat(_ session: SessionSummary, animated: Bool) {
        guard let services, let navigation = navigationController else { return }
        Haptics.play(.soft)
        let chat = makeChat(services.chat(for: session))
        chat.hidesBottomBarWhenPushed = true
        chat.navigationItem.largeTitleDisplayMode = .never
        ChatViewController.push(chat, on: navigation, animated: animated) {}
    }

    /// `anchor`: the row or thumbnail Share… was chosen on ([mac-audit] Mac audit J3: the popover pointed at the page's
    /// corner); `item` the viewer's bar button.
    private func share(_ record: ArtifactRecord, from item: UIBarButtonItem?, presenter: UIViewController? = nil, anchor: UIView? = nil) {
        guard isCurrentLibrary else { return }
        let host = presenter ?? self
        if !ArtifactFiles.isGatewayFile(record) {
            let sheet = UIActivityViewController(activityItems: [URL(string: record.value) ?? record.value], applicationActivities: nil)
            SheetStyle.anchorPopover(sheet, item: item, sourceView: anchor, in: host)
            host.present(sheet, animated: true)
            return
        }
        fetchGatewayFile(record, presenter: presenter, verb: String(localized: "Share")) { [weak anchor] url, host in
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            SheetStyle.anchorPopover(sheet, item: item, sourceView: anchor, in: host)
            host.present(sheet, animated: true)
        }
    }

    private func openImage(_ record: ArtifactRecord) {
        guard isCurrentLibrary, previewHost.presentedViewController == nil else { return }
        let list = visibleImages.contains(where: { $0.id == record.id }) ? visibleImages : [record]
        let index = list.firstIndex { $0.id == record.id } ?? 0
        let viewer = ArtifactImageViewer(records: list, index: index, previews: previews, showInChat: { [weak self] record in
            self?.showInChat(record)
        }, share: { [weak self] record, item in
            guard let self, let presented = self.previewHost.presentedViewController else { return }
            self.share(record, from: item, presenter: presented)
        })
        viewer.stageSource = { [weak self] in self?.stageSourceChat($0) == true }
        previewHost.present(ArtifactImageViewer.wrap(viewer), animated: !InkBotMotion.reduced)
    }

    /// Opens a file or link (§5.6): a spinner on the row, "Downloading <name>…" with Cancel after 0.5 s; a newer tap
    /// supersedes the old.
    private func presentLibraryFile(_ record: ArtifactRecord, account: GatewayAccount) {
        let client = store.client
        let profile = record.profile ?? "default"
        let bot = PagesNames.botName(profile, bots: services?.bots ?? [])
        let origin = [bot, store.displayTitle(record)].filter { !$0.isEmpty }.joined(separator: " · ")
        let page = InkFilePage(name: record.label, origin: origin) { [weak self] in
            guard let self, self.services?.account?.id == account.id else { throw CancellationError() }
            let data = try await ArtifactFiles.download(client, record)
            try Task.checkCancellation()
            guard self.services?.account?.id == account.id else { throw CancellationError() }
            let url = ArtifactFiles.previewURL(account: account, record: record)
            try await ArtifactFiles.save(data, to: url)
            try Task.checkCancellation()
            guard self.isCurrentLibrary else { throw CancellationError() }
            self.fileSizes[record.id] = data.count
            self.documentPictures.removeObject(forKey: (record.id + String(record.timestamp)) as NSString)
            if ["md","txt","csv","tsv","markdown"].contains(ArtifactFiles.fileExtension(record.value)) {
                self.snippets[record.id] = String(decoding: data.prefix(650), as: UTF8.self).pgTrim
            }
            self.scheduleItemReconfigure(.row(record.id))
            return url
        }
        page.measure(ChatWorkspace(client: client, profile: profile), path: record.value, session: record.sessionId)
        page.valid = { [weak self] in self?.services?.account?.id == account.id }
        page.keepsPreviewForDialogs = showInChatOverride == nil
        if !record.sessionId.isEmpty {
            page.source = { [weak self] in self?.showInChat(record) }
            page.stageSource = { [weak self] in self?.stageSourceChat(record) == true }
        }
        page.details = { [weak self, weak page] in
            self?.fileDetails(record, preview: page?.keepsPreviewForDialogs == true ? page : nil)
        }
        page.pin = { [weak self, weak page] in
            guard let self else { return nil }
            return PinActions.action(pinned: self.pins.isPinned(record)) { [weak self, weak page] in
                guard let self, let page, page.valid() else { return }
                PinActions.toggle(record, pins: self.pins, from: page)
            }
        }
        if services?.readOnlyGateway == false {
            page.process = { [weak self, weak page] in
                self?.process([record], preview: page?.keepsPreviewForDialogs == true ? page : nil)
            }
        }
        page.reader = { [weak self] url in
            guard let self, self.isCurrentLibrary else { return nil }
            let opening = ArtifactFiles.opening(record)
            let markdown: Bool
            let language: String?
            if case .text(let md, let lang) = opening {
                guard ArtifactFiles.opensAsText(opening, bytes: self.fileSizes[record.id] ?? 0) else { return nil }
                markdown = md
                language = lang
            } else if opening == .html {
                markdown = false
                language = "html"
            } else { return nil }
            let viewer = ArtifactTextViewController(title: record.label, markdown: markdown, language: language) {
                try await Task.detached { try String(contentsOf: url, encoding: .utf8) }.value
            }
            if opening == .html { viewer.htmlPreview = url }
            viewer.shareItem = { url }
            viewer.openInQuickLook = { [weak viewer] in
                if let viewer { QuickLookPresenter.present(url: url, from: viewer) }
            }
            if markdown { ArtifactLinkedNotes.wire(viewer, record: record, client: client, account: account) }
            return viewer
        }
        page.show(from: previewHost)
    }

    func open(_ record: ArtifactRecord) {
        guard isCurrentLibrary else { return }
        actionFailure.clear()
        let opening = ArtifactFiles.opening(record)
        if opening == .link {
            if let url = URL(string: record.value) { LinkOpener.openOutside(url) }
            return
        }
        if opening == .image { openImage(record); return }
        let account = store.account
        if InkFilePage.enabled {
            presentLibraryFile(record, account: account)
            return
        }
        let client = store.client
        startOpening(record) { [weak self] in
            let data = try await ArtifactFiles.download(client, record)
            guard !Task.isCancelled, let self, self.isCurrentLibrary else { return }
            if self.isInkBotLibrary {
                self.fileSizes[record.id] = data.count
                self.documentPictures.removeObject(forKey: (record.id + String(record.timestamp)) as NSString)
                if ["md","txt","csv","tsv","markdown"].contains(ArtifactFiles.fileExtension(record.value)) {
                    self.snippets[record.id] = String(decoding: data.prefix(650), as: UTF8.self).pgTrim
                }
                self.scheduleItemReconfigure(.row(record.id))
            }
            let url = ArtifactFiles.previewURL(account: account, record: record)
            if case .text(let markdown, let language) = opening, ArtifactFiles.opensAsText(opening, bytes: data.count) {
                let viewer = ArtifactTextViewController(title: record.label, markdown: markdown, language: language) {
                    // A text that isn't UTF-8 can't be shown here: the viewer offers Open in Quick Look (§5.6).
                    guard let text = String(data: data, encoding: .utf8) else { throw PagesMessageError(String(localized: "This file isn’t plain text.")) }
                    return text
                }
                viewer.shareItem = {
                    try await ArtifactFiles.save(data, to: url)
                    return url
                }
                viewer.openInQuickLook = { [weak viewer] in
                    guard let viewer else { return }
                    // The text is already in memory: it's only saved to disk, so no "Downloading…" HUD.
                    QuickLookPresenter.open(from: viewer, busy: nil) {
                        try await ArtifactFiles.save(data, to: url)
                        return url
                    }
                }
                if markdown { ArtifactLinkedNotes.wire(viewer, record: record, client: client, account: account) }   // [morepages]
                self.wireAsk(viewer, for: record)
                self.showBeside(viewer, for: record)
                return
            }
            try await ArtifactFiles.save(data, to: url)
            guard !Task.isCancelled, self.isCurrentLibrary else { return }
            if opening == .html {
                // Quick Look draws the page; Source reads its text (D-P8).
                let source = String(decoding: data.prefix(ArtifactFiles.textLimit), as: UTF8.self)
                let viewer = ArtifactTextViewController(title: record.label, markdown: false, language: "html") { source }
                // Verify round 3: a page without a viewport tag previews at the phone's width (Share keeps the file).
                var preview = url
                if let fitted = ArtifactFiles.previewHTML(data) {
                    let copy = ArtifactFiles.previewCopyURL(for: url)
                    if (try? await ArtifactFiles.save(fitted, to: copy)) != nil { preview = copy }
                }
                guard !Task.isCancelled, self.isCurrentLibrary else { return }
                viewer.htmlPreview = preview
                viewer.shareItem = { url }
                self.wireAsk(viewer, for: record)
                self.showBeside(viewer, for: record)
                return
            }
            QuickLookPresenter.present(url: url, from: self)
        }
    }

    /// [artifact-ask] Wires the inline Ask bar on an opened text/markdown/HTML artifact to its originating chat.
    private func wireAsk(_ viewer: ArtifactTextViewController, for record: ArtifactRecord) {
        guard let services, isCurrentLibrary, !services.readOnlyGateway,
              let session = ArtifactDraftTarget.sourceChat([record]) else { return }
        let botName = PagesNames.botName(session.profile, bots: services.bots)
        viewer.askBotName = botName
        viewer.askFilePath = record.value
        let accountID = store.account.id
        viewer.libraryAsk = { [weak services, weak store] text, display in
            guard let services, services.account?.id == accountID, !services.readOnlyGateway,
                  let store, !store.hidden.isHidden(record) else { return false }
            let chat = services.chat(for: session)
            guard !(chat is UnavailableChat) else { return false }
            if case .signedOut = chat.connection { return false }
            if let live = chat as? LiveChatSession {
                guard !live.chatGone else { return false }
                live.send(text, display: display)
            } else { chat.send(text) }
            return true
        }
    }

    /// A gateway file is downloaded, then shared as a file (§5.6) or ([mac-audit] Mac audit J1) saved, with the same
    /// row spinner and notice as Open. `deliver` gets the file on disk and the controller to present over.
    /// `verb`: what the failure alert says couldn't be done ("Couldn’t Share …"; audit 863: it said Open).
    private func fetchGatewayFile(_ record: ArtifactRecord, presenter: UIViewController?, verb: String,
                                  deliver: @escaping (URL, UIViewController) -> Void) {
        guard isCurrentLibrary else { return }
        let account = store.account
        let client = store.client
        // From the image viewer the notice shows over the viewer (the page is under it).
        startOpening(record, noticeFrom: presenter, verb: verb) { [weak self] in
            let data = try await ArtifactFiles.download(client, record)
            guard !Task.isCancelled, let self, self.isCurrentLibrary else { return }
            let url = ArtifactFiles.previewURL(account: account, record: record)
            try await ArtifactFiles.save(data, to: url)
            guard !Task.isCancelled, self.isCurrentLibrary else { return }
            self.finishOpening(record.id)
            deliver(url, presenter ?? self)
        }
    }

    /// Runs `work` for `record` with the row spinner and, after 0.5 s, the "Downloading <name>…" notice with Cancel
    /// (cancelled work is never presented). The notice goes as soon as the work ends, fails or is superseded.
    private func startOpening(_ record: ArtifactRecord, noticeFrom: UIViewController? = nil, verb: String = String(localized: "Open"),
                              _ work: @escaping () async throws -> Void) {
        opening?.task.cancel()
        actionFailure.clear()
        dismissDownloadNotice()
        openingRow = record.id
        reload(animated: false)
        let notice = DispatchWorkItem { [weak self] in
            guard let self, self.isCurrentLibrary, self.openingRow == record.id else { return }
            // UX study #152: the Undo pill's look and hold, with Cancel.
            self.downloadHUD = UndoPill.show(label: String(localized: "Downloading \(record.label)…"), actionTitle: String(localized: "Cancel"), duration: 60,
                                             in: noticeFrom ?? self) { [weak self] in
                self?.opening?.task.cancel()
                self?.finishOpening(record.id)
            }
        }
        downloadNotice = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: notice)
        let task = Task { [weak self] in
            do {
                try await work()
                // A second tap on the same file now owns its spinner and route.
                guard !Task.isCancelled else { return }
                self?.finishOpening(record.id)
            } catch {
                guard let self else { return }
                if error is CancellationError || Task.isCancelled {
                    // Superseded or cancelled: the newer open owns the spinner and the notice.
                    return
                }
                self.finishOpening(record.id)
                guard self.isCurrentLibrary else { return }
                let title = String(localized: "Couldn’t \(verb) \(record.label)")
                let reason = PageStates.scrubbed(ArtifactFiles.failureText(error, image: false))
                let missing = ArtifactFiles.isMissing(error)
                if missing { self.store.dropGone(record.id) }
                if let noticeFrom {
                    guard noticeFrom.viewIfLoaded?.window != nil else { return }
                    // The image viewer covers the list. Keep feedback in that viewer's window.
                    FailureAlert.present(title: title, reason: reason, from: noticeFrom)
                    return
                }
                guard self.viewIfLoaded?.window != nil else { return }
                PagesHaptics.error()
                let retry: (() -> Void)? = missing ? nil : { [weak self] in
                    guard let self, self.isCurrentLibrary, self.records[record.id] == record,
                          !self.hidden.isHidden(record), self.presentedViewController == nil else { return }
                    self.startOpening(record, verb: verb, work)
                }
                self.actionFailure.show(title, message: reason, in: self, identifier: "library.file.failure", retry: retry)
            }
        }
        opening = (record.id, task)
    }

    private var downloadNotice: DispatchWorkItem?
    private var downloadHUD: UndoPill?

    private func dismissDownloadNotice() {
        downloadNotice?.cancel()
        downloadNotice = nil
        downloadHUD?.dismiss(animated: false)
        downloadHUD = nil
    }

    private func finishOpening(_ id: String) {
        guard openingRow == id || opening?.id == id else { return }
        dismissDownloadNotice()
        if openingRow == id { openingRow = nil }
        if opening?.id == id { opening = nil }
        reload(animated: false)
    }
}

/// Keep the hosted-image indicator separate from the fallback file type.
struct ArtifactThumbnailView: View {
    var record: ArtifactRecord
    var image: UIImage?
    var hosted: Bool = false
    /// On the All filter, an image among rows: 10 pt continuous corners (UX study #88). The Images filter's grid is square.
    var rounded: Bool = false
    /// [pins] A small pin in the corner.
    var pinned: Bool = false

    var body: some View {
        GeometryReader { geo in
            let thumbnailShape = RoundedRectangle(cornerRadius: rounded ? InkBotShape.radius(10, .card) : 0, style: .continuous)
            ZStack {
                Rectangle().fill(Color.inkBotFill3)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    ArtifactRowView.icon(record, size: min(48, geo.size.width, geo.size.height))
                }
            }
            .clipShape(thumbnailShape)   // Mac polish #118: the look's 4 pt
            .inkBotPointerFill(thumbnailShape)
            .overlay(alignment: .bottomTrailing) {
                if hosted { Image(systemName: "globe").foregroundStyle(Color.inkBotLabel3).padding(dp(4)) }
            }
            .overlay(alignment: .topTrailing) {
                if pinned {
                    Image(systemName: "pin.fill").inkBotSymbolFont(10, weight: .semibold, cap: 14).foregroundStyle(Color.inkBotOnTintFill)
                        .frame(width: dp(20), height: dp(20)).background(Circle().fill(Color.inkBotOrange)).padding(dp(6))
                        .accessibilityHidden(true)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A file or link row: a 44 pt type icon, the name (middle-truncated), "<chat> · 6:20 PM", ⋯.
/// [artifact-rows] Owner 2026-11-10 (design pick 10): on the iPhone and iPad's list the time stands at the trailing edge
/// of the name's line, the second line is the chat alone, and the row has no ⋯: touch and hold opens the same menu and
/// the swipes pin and remove, as on Bots, Sessions and Jobs. The Mac (a pointer, no swipes), its grid's cards, the
/// accessibility text sizes and rows without `edge` keep the row as it was.
struct ArtifactRowView: View {
    var record: ArtifactRecord
    var subtitle: String
    var busy: Bool
    var missing: Bool
    var picture: UIImage? = nil
    /// [pins] A pin after the count, before ⋯.
    var pinned: Bool = false
    /// [mac-tools] A card of the Mac's grid: its own edges, so less room at the sides.
    var card: Bool = false
    /// [artifact-rows] The chat and the time apart, for the edged row.
    var edge: (chat: String, when: String)? = nil
    var menu: () -> UIMenu
    @Environment(\.dynamicTypeSize) private var typeSize

    private var edged: Bool { edge != nil && !card && !DeviceWord.isMac && !typeSize.isAccessibilitySize }

    @ViewBuilder static func icon(_ record: ArtifactRecord, size: CGFloat) -> some View {
        if record.kind == .link {
            Image(systemName: "link").foregroundStyle(Color.inkBotTint)
        } else {
            let kind: MediaKinds.Kind = record.kind == .image ? .image : MediaKinds.kind(forExtension: ArtifactFiles.fileExtension(record.value))
            MediaKindIcon(kind: kind, fileName: record.value, size: size)
        }
    }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let compact = !DeviceWord.isMac && InkBotListStyle.compact && !large
        HStack(alignment: large ? .top : .center, spacing: DeviceWord.isMac ? dp(12) : InkBotListStyle.gap) {
            ZStack {
                if busy { ProgressView() }
                else if let picture { Image(uiImage: picture).renderingMode(.original).resizable().scaledToFit() }
                else { Self.icon(record, size: Density.ios(36, 30)) }
            }
            // [ui-sizing 2026-11-09] A 36 pt icon (30 in Compact) × UI Scale, as Tasks' and Jobs' rows: the 44 pt icon and
            // ⋯ made a one-line name's row 64 pt.
            .frame(width: Density.ios(36, 30), height: Density.ios(36, 30))
            VStack(alignment: .leading, spacing: DeviceWord.isMac ? dp(2) : InkBotListStyle.textGap) {
                HStack(alignment: .firstTextBaseline, spacing: dp(10)) {
                    Text(record.label.isEmpty ? record.value : record.label)
                        .font(Font.inkBot(DeviceWord.isMac ? .callout : compact ? .subheadline : .body,
                                          weight: DeviceWord.isMac ? .regular : .medium))
                        .foregroundStyle(missing ? Color.inkBotLabel2 : Color.inkBotLabel)
                        .lineLimit(large ? 3 : (record.repeatBadge == nil || card || edged ? 1 : 2))   // [morepages] the name wraps before the badge squeezes it
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if edged, let when = edge?.when, !when.isEmpty {
                        Text(when).font(Font.inkBot(.footnote)).monospacedDigit().foregroundStyle(Color.inkBotLabel2).lineLimit(1).fixedSize()
                    }
                    if card, let badge = record.repeatBadge { badgeText(badge) }
                }
                let second = edged ? (edge?.chat ?? "") : subtitle
                if card, !large, let chat = edge?.chat, !chat.isEmpty, chat != second {
                    // [Mac UI check 2026-11-13] A card in the Mac's narrow grid: the line under the name has the card's
                    // whole width (the count rides the name's line), and when the chat and its time don't both fit the
                    // time goes first ("Project notes · 10…" said neither).
                    ViewThatFits(in: .horizontal) {
                        secondLine(second, large: large)
                        secondLine(chat, large: large)
                    }
                } else if !second.isEmpty {
                    secondLine(second, large: large)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // [morepages] "×3": this chat named the file or link three times (3x-morepages §2).
            if !card, let badge = record.repeatBadge {
                badgeText(badge)
            }
            // Mac polish #117: the pin after the count, beside ⋯, so the pins stand in one column whether a row has a
            // count or not.
            if pinned {
                Image(systemName: "pin.fill").inkBotSymbolFont(12, cap: 18).foregroundStyle(Color.inkBotOrange)
                    .accessibilityLabel("Pinned").accessibilityIdentifier("artifact-pinned")
            }
            if !edged {
                UIMenuButton(menu: menu, label: String(localized: "Actions for \(record.label)"))
                    .frame(width: dp(44), height: dp(44))
                    .padding(.vertical, -dp(6))   // [ui-sizing] its 44 pt touch reaches into the padding, not the row's height
            }
        }
        .padding(.leading, card ? dp(10) : ArtifactsViewController.gridInset)
        .padding(.trailing, card ? 0 : edged ? ArtifactsViewController.gridInset : dp(6))
        .padding(.vertical, large ? dp(12) : card ? dp(10) : Density.compact ? dp(6) : dp(10))
        .frame(minHeight: DeviceWord.isMac ? (large || card ? dp(64) : Density.ios(56, 46)) : InkBotListStyle.minimumHeight)
        .contentShape(Rectangle())
    }

    private func secondLine(_ words: String, large: Bool) -> some View {
        Text(words)
            .font(Font.inkBot(DeviceWord.isMac || InkBotListStyle.compact ? .footnote : .subheadline))
            .foregroundStyle(Color.inkBotLabel2)
            .lineLimit(large ? 3 : 1)
    }

    private func badgeText(_ badge: String) -> some View {
        Text(badge)
            .font(Font.inkBot(.footnote).monospacedDigit())
            .foregroundStyle(Color.inkBotLabel2)
            .fixedSize()
            .accessibilityLabel(record.repeatSpoken ?? badge)
            .accessibilityIdentifier("artifact-repeats")
    }
}

/// Native lists share the horizontally scrolling task filter. Mac and Desktop Look retain their outlined strip.
final class ArtifactFilterBar: UIView {
    private static let titles = [String(localized: "All"), String(localized: "Images"),
                                 String(localized: "Files"), String(localized: "Links")]
    private let stack = UIStackView()
    private var selected = 0
    private let changed: (Int) -> Void
    /// The Desktop Look's outlined strip in place of the controls (UISegmentedControl draws iOS 26's pill whatever
    /// it is given, which the look must not show).
    private var strip: UIView?
    private var stripHost: UIViewController?
    private let stripChoice = ArtifactFilterChoice()
    private var themeObserver: NSObjectProtocol?

    isolated deinit {
        if let themeObserver { NotificationCenter.default.removeObserver(themeObserver) }
    }

    private let inTitleBar: Bool

    init(inTitleBar: Bool = false, changed: @escaping (Int) -> Void) {
        self.inTitleBar = inTitleBar
        self.changed = changed
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.spacing = dp(8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        build()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (bar: ArtifactFilterBar, previous) in
            // Rebuilt on every size change: the titles' font is read when the segments are made.
            if previous.preferredContentSizeCategory != bar.traitCollection.preferredContentSizeCategory { bar.build() }
        }
        themeObserver = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.build() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func build() {
        strip?.removeFromSuperview()
        strip = nil
        stripHost = nil
        // [mac-ui-audit 2026-12-04] The Mac draws the strip in both looks: on the see-through card iOS 26's segmented
        // control drew its chosen pill near black (#070B12 on a #2A2C30 track; the pill is a backdrop, and behind a
        // half-clear card it finds nothing), so "All" looked sunk in rather than chosen.
        if Theme.isDesktop || DeviceWord.isMac {
            stripChoice.index = selected
            let host = UIHostingController(rootView: ArtifactFilterStrip(titles: Self.titles, choice: stripChoice) { [weak self] index in
                guard let self else { return }
                self.selected = index
                self.changed(index)
            })
            host.view.backgroundColor = .clear
            host.sizingOptions = .intrinsicContentSize
            host.view.accessibilityIdentifier = "artifacts.filter"
            #if targetEnvironment(macCatalyst)
            MacTitleBarClick.markInteractive(host.view)
            #endif
            stack.isLayoutMarginsRelativeArrangement = !inTitleBar
            stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: dp(16), bottom: 0, trailing: dp(16))
            stack.addArrangedSubview(host.view)
            strip = host.view
            stripHost = host
            return
        }
        stack.isLayoutMarginsRelativeArrangement = false
        let list = InkBotListSegments(frame: .zero)
        list.control.accessibilityIdentifier = "artifacts.filter"
        list.control.addAction(UIAction { [weak self, weak list] _ in
            guard let self, let index = list?.control.selectedSegmentIndex, Self.titles.indices.contains(index) else { return }
            self.select(index)
            self.changed(index)
        }, for: .valueChanged)
        stack.addArrangedSubview(list)
        list.heightAnchor.constraint(equalToConstant: InkBotListMetrics.height).isActive = true
        strip = list
        select(selected)
    }

    func select(_ index: Int) {
        selected = index
        stripChoice.index = index
        (strip as? InkBotListSegments)?.display(Self.titles, selected: index)
    }
}

@Observable final class ArtifactFilterChoice { var index = 0 }

/// [ui-hunt] The Desktop Look's filter: the desktop's outlined strip, whole labels.
private struct ArtifactFilterStrip: View {
    let titles: [String]
    @Bindable var choice: ArtifactFilterChoice
    let changed: (Int) -> Void

    var body: some View {
        DesktopSegmentStrip(options: titles.enumerated().map { ($0.element, $0.offset) },
                            selection: Binding(get: { choice.index }, set: { choice.index = $0; changed($0) }),
                            ticks: false)   // `pickSegment` plays the tick
            .accessibilityElement(children: .contain)
    }
}

#if DEBUG
extension ArtifactsViewController {
    /// [mac-audit] `-InkBotDebugMacShotsFiles` (MacShots): the menus the first rows open, and what each would hand a
    /// drop out of the app, as (label, menu, provider).
    func debugMenus() -> [(String, UIMenu, NSItemProvider?)] {
        var out: [(String, UIMenu, NSItemProvider?)] = []
        var seen = Set<String>()
        for item in dataSource.snapshot().itemIdentifiers {
            switch item {
            case .row(let id), .image(let id):
                guard let record = records[id], !seen.contains("r\(record.kind)") else { continue }
                seen.insert("r\(record.kind)")
                out.append(("row \(record.kind) \(record.label)", menu(for: record, missing: false), dragOutProvider(record)))
            default:
                continue
            }
        }
        return out
    }

    /// [mac-tools] `-InkBotDebugMacShotsGrids` (MacShots): opens the file or link named `label`, as a click on its card.
    func debugOpen(_ label: String) {
        guard let record = records.values.first(where: { $0.label == label }), let path = dataSource.indexPath(for: .row(record.id)) else {
            print("grids tour: no card \(label)"); return
        }
        collectionView.selectItem(at: path, animated: false, scrollPosition: [])
        collectionView(collectionView, didSelectItemAt: path)
    }
}
#endif

@MainActor enum InkBotLibraryMetadata {
    static func preview(_ picture: UIImage?, quickLook: @autoclosure () -> UIImage?) -> UIImage? {
        picture ?? quickLook()
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first == "zh-Hans" ? "zh_Hans_CN" : "en_US")
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static func time(_ milliseconds: Double, now: Date = Date()) -> String {
        guard milliseconds.isFinite, milliseconds > 0 else { return "" }
        let date = Date(timeIntervalSince1970: milliseconds / 1000)
        return relative.localizedString(for: min(date, now), relativeTo: now)
    }
}

/// Library previews use only the existing, permission-checked cache. A document without
/// a thumbnail shows its file type instead of simulated document content.
private final class InkBotLibraryCell: SoftCardListCell {
    static let tileRadius: CGFloat = 16

    private final class TileBacking: UIView {
        private let surface = SoftCardSurface()
        let pressed = UIView()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            surface.radius = InkBotLibraryCell.tileRadius
            pressed.backgroundColor = InkBotPalette.cellPressed
            pressed.layer.cornerRadius = InkBotLibraryCell.tileRadius
            pressed.layer.cornerCurve = .continuous
            addSubview(surface)
            addSubview(pressed)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            surface.frame = bounds
            pressed.frame = bounds
        }
    }

    private var tileBacking: TileBacking?

    func showTileSurface(pressed: Bool) {
        let backing = tileBacking ?? TileBacking()
        tileBacking = backing
        if backgroundView !== backing {
            backgroundConfiguration = nil
            backgroundView = backing
        }
        backing.pressed.isHidden = !pressed
    }

    func clearTileSurface() {
        if let tileBacking, backgroundView === tileBacking {
            backgroundView = nil
        }
        tileBacking?.pressed.isHidden = true
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        clearTileSurface()
    }
}

private struct InkBotLibraryItem: View {
    static let previewHeight: CGFloat = 88
    let record: ArtifactRecord
    let source: String
    let image: UIImage?
    let grid: Bool
    var snippet: String? = nil
    let pinned: Bool
    let busy: Bool
    let failed: Bool
    let movePin: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var fileType: String {
        if record.kind == .link { return String(localized: "Link") }
        let ext = ArtifactFiles.fileExtension(record.value).uppercased()
        if !ext.isEmpty && ext.count < 10 { return ext }
        return record.kind == .image ? String(localized: "Image") : String(localized: "File")
    }

    private var caption: String {
        let time = grid ? "" : InkBotLibraryMetadata.time(record.timestamp)
        let includeType = grid || !record.label.lowercased().hasSuffix("." + fileType.lowercased())
        return [time, source, includeType ? fileType : "", record.repeats > 1 ? "×\(record.repeats)" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: InkBotRadius.control, style: .continuous)
        return ZStack {
            shape.fill(grid || image != nil ? Color.inkBotFill3 : Color.clear)
            if let image {
                GeometryReader { proxy in
                    // Keep a document's heading in the crop. A centered crop of the
                    // first page can show only whitespace for a short document.
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height,
                               alignment: record.kind == .image ? .center : .top)
                        .clipped()
                }
            } else if grid, let snippet, !snippet.isEmpty {
                Text(verbatim: snippet).font(Font.inkBot(.caption)).lineLimit(5).foregroundColor(.inkBotLabel2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
            } else if !busy {
                ArtifactRowView.icon(record, size: grid ? 48 : InkBotListStyle.slot)
            }
            if busy { ProgressView() }
        }
        .clipShape(RoundedRectangle(cornerRadius: grid || image != nil ? InkBotRadius.control : 0, style: .continuous))
        .overlay {
            if image != nil && (!grid || record.kind != .image) {
                shape.strokeBorder(Color.inkBotStroke, lineWidth: 1)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if failed && !busy {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(Font.inkBotSystem(size: grid ? 13 : 10, weight: .semibold))
                    .foregroundStyle(Color.inkBotOrange).padding(InkBotSpace.s4).background(.regularMaterial, in: Circle())
                    .padding(grid ? 6 : 0)
            }
        }
        .overlay(alignment: movePin ? .topLeading : .topTrailing) {
            if pinned {
                Image(systemName: "pin.fill").font(Font.inkBotSystem(size: grid ? 11 : 9, weight: .semibold))
                    .padding(grid ? 5 : 3).background(.regularMaterial, in: Circle())
                    .padding(grid ? 6 : 2)
            }
        }
        .accessibilityHidden(true)
    }

    private var labels: some View {
        let compact = !grid && InkBotListStyle.compact && !typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: grid ? InkBotSpacing.titleGap : InkBotListStyle.textGap) {
            Text(verbatim: record.label.isEmpty ? record.value : record.label)
                .font(grid ? Font.inkBot(.subheadline, weight: .semibold) : Font.inkBot(compact ? .subheadline : .body, weight: .medium))
                .foregroundStyle(Color.inkBotLabel)
                .lineLimit(grid || typeSize.isAccessibilitySize ? 2 : 1).truncationMode(.middle)
            Text(caption).font(grid ? Font.inkBot(.caption) : Font.inkBot(compact ? .footnote : .subheadline))
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).foregroundStyle(Color.inkBotLabel2)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    var body: some View {
        Group {
            if grid {
                VStack(alignment: .leading, spacing: InkBotSpacing.itemGap) {
                    preview.frame(height: Self.previewHeight)
                    labels
                }
                .padding(InkBotSpacing.itemGap)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(spacing: InkBotListStyle.gap) {
                    preview.frame(width: InkBotListStyle.slot, height: InkBotListStyle.slot)
                    labels
                }
                .padding(.vertical, InkBotListStyle.verticalInset)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: InkBotListStyle.minimumHeight)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(pinned ? String(localized: "Pinned") : "")
    }
}

/// One ordered, loaded scope for the selection bar and its optional menu.
struct ArtifactLibrarySelection {
    let selected: [String]
    let order: [String]

    func swept(from anchor: String, to end: String) -> Set<String> {
        let marks = Set(selected)
        guard let start = order.firstIndex(of: anchor), let finish = order.firstIndex(of: end) else { return marks }
        let range = order[min(start, finish)...max(start, finish)]
        return marks.contains(anchor) ? marks.subtracting(range) : marks.union(range)
    }

    private let loaded: Set<String>
    var allSelected: Bool { !loaded.isEmpty && Set(selected) == loaded }
    var toggledAll: Set<String> { allSelected ? [] : loaded }

    init(loaded: [String], marked: Set<String>) {
        order = loaded
        self.loaded = Set(loaded)
        selected = loaded.filter(marked.contains)
    }
}

enum ArtifactDraftTarget: Equatable {
    case source(SessionSummary)
    case agent(Bot)

    // A session ID is only unique within a profile. Old pins may have no profile or recent index entry.
    static func sourceChat(_ files: [ArtifactRecord]) -> SessionSummary? {
        guard let first = files.first, !first.sessionId.pgTrim.isEmpty else { return nil }
        let key = ArtifactIndex.key(profile: first.profile, id: first.sessionId)
        guard files.allSatisfy({ ArtifactIndex.key(profile: $0.profile, id: $0.sessionId) == key }) else { return nil }
        let profile = first.profile?.pgTrim ?? ""
        return SessionSummary(id: first.sessionId, profile: profile.isEmpty ? "default" : profile,
                              title: first.sessionTitle, preview: nil, lastActive: nil, source: nil, unread: false, isRunning: false)
    }

    static func resolve(_ files: [ArtifactRecord], agent: String?, bots: [Bot]) -> Self? {
        guard !files.isEmpty else { return nil }
        guard let agent else { return sourceChat(files).map(Self.source) }
        return bots.first { $0.id == agent && !$0.hidden }.map(Self.agent)
    }
}

private struct InkBotFileRequest: View {
    let files: [ArtifactRecord]
    let agents: [Bot]
    let prepare: (String, String?) -> String?
    @State private var request = ""
    @State private var agent: String?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(files) { file in
                        Label(file.label, systemImage: "doc").lineLimit(2).truncationMode(.middle)
                    }
                    Picker("Agent", selection: $agent) {
                        if ArtifactDraftTarget.sourceChat(files) != nil {
                            Text("Source conversation").tag(String?.none)
                        } else {
                            Text("Choose a Bot").tag(String?.none)
                        }
                        ForEach(agents, id: \.id) { bot in Text(bot.name).tag(Optional(bot.id)) }
                    }
                }
                Section {
                    if files.count > 1 {
                        Button("Compare files") { request = String(localized: "Compare files") }
                    }
                    ForEach([String(localized: "Summarize"), String(localized: "Translate to Chinese"),
                             String(localized: "Extract key data"), String(localized: "Create slides")], id: \.self) { title in
                        Button(title) { request = title }
                    }
                    TextField("Your instructions", text: $request, axis: .vertical)
                        .lineLimit(2...6).accessibilityIdentifier("library.request")
                } footer: {
                    Text("Review the file references in chat before sending. The agent needs access to the original files.")
                }
            }
            .inkBotGroupedPage()
            .navigationTitle("Continue with Agent").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review in Chat") { issue = prepare(request.pgTrim, agent) }
                        .disabled(request.pgTrim.isEmpty).accessibilityIdentifier("library.review")
                }
            }
            .onChange(of: agent) { issue = nil }
            .safeAreaInset(edge: .bottom) {
                if let issue {
                    InkBotBanner(tone: .danger, title: issue, recordError: false, onDismiss: { self.issue = nil })
                        .accessibilityIdentifier("library.request.failure")
                        .padding(.horizontal, dp(16)).padding(.vertical, dp(8))
                        .background(Color.inkBotPage)
                        .onAppear { InkBotAnnounce.say(issue, priority: .high, coalesce: true) }
                }
            }
        }
    }
}
