// The Jobs tab (docs/spec/1x-pages.md §3.4): the scope's jobs in the web's sections (Needs Attention, Running,
// Scheduled, Paused, Completed folded), painted from the disk cache in the first frame, then refreshed. Rows: title +
// schedule words + next run, a hold menu, swipes (Pause/Resume and Run leading, Dismiss and Delete trailing).
// Search behind the bar's magnifier; the scope pill under the title.

import SwiftUI
import UIKit

final class JobsViewController: UIViewController, UICollectionViewDelegate, UISearchResultsUpdating {
    // [jobs] `.empty` (the "No Jobs" words when blueprints follow them) and `.blueprints` (docs/spec/3x-jobs.md §6.6).
    private nonisolated enum Section: Hashable { case group(JobWords.Section), skeleton, count, empty, blueprints }
    private nonisolated enum Item: Hashable { case job(String), showCompleted, skeleton(Int), slow, count(String), emptyNote(String), blueprint(String) }

    let store: JobsStore
    let scope: PagesScope
    private weak var services: PagesServices?
    private let makeChat: (any ChatSessionModel) -> UIViewController
    let actions: JobActions

    /// [m9/ipad] The placeholder beside the list drops "Choose an item" while the list is empty; it hears when that flips.
    /// UIKit's `contentUnavailableConfiguration` can't be overridden (it lives in an extension), so writes go through here.
    private var emptyConfiguration: (any UIContentConfiguration)? {
        get { BackdropState.unwrap(contentUnavailableConfiguration) }
        set {
            let flipped = (contentUnavailableConfiguration == nil) != (newValue == nil)
            contentUnavailableConfiguration = BackdropState.wrap(newValue)   // [backdrop-cards] a soft card on Soft Cards
            // [mac] Stress test 2026-10-28 round 8: placed as it's set. A state set after the last layout (each reload
            // writes a fresh one) kept the system's centring until something laid the page out again, so its title
            // stood 17 to 22 pt above the detail placeholder's.
            inkBotPlaceMacEmptyTitle()
            guard flipped else { return }
            NotificationCenter.default.post(name: DetailPlaceholderViewController.listStateChanged, object: self)
        }
    }

    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var rows: [String: JobRowModel] = [:]
    private var sections: [(JobWords.Section, [String])] = []
    private var query = ""
    private var completedOpen = false
    private lazy var skeleton = InkBotDelayedShow(after: RosterStateCopy.indicatorAfter, while: { [weak self] in self.map { !$0.store.hasList && $0.store.loading } ?? false },
                                              onShow: { [weak self] in self?.reload(animated: false) })
    /// UX study #206: a stalled first load says the gateway is slow, with Try Again.
    private let slowClock = SlowLoadClock()
    private var minuteTimer: Timer?
    private var notices: PageNoticeHost!
    private let scopeItem = ScopeBarItem()
    /// [morepages] Search behind the bar's magnifier (3x-morepages §5).
    private var searchCapsule: PageBarCapsule?
    private var scopeObserver: UUID?
    private var observing = false
    private let pull = ListPullCycle()
    // [jobs] New Job (docs/spec/3x-jobs.md §4.5) and the blueprints the list offers.
    private lazy var addItem: UIBarButtonItem = {
        // A symbol image, not `systemItem: .add`: the Desktop Look's quiet grey glyph needs an image to work on (#124).
        let item = UIBarButtonItem(image: InkGlyph.barImage("plus"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.actions.newJob(from: self)
        })
        item.accessibilityLabel = String(localized: "New Job")
        item.accessibilityIdentifier = "jobs.new"
        DesktopBars.markThin(item)   // [mac] Stress test 2026-10-28 #58: as heavy as the magnifier beside it
        return item
    }()
    // Approvals are independent of inbox.list support.
    var notificationInbox: AIInbox? {
        guard let services, services.gateway === store.client else { return nil }
        return AIInbox.shared(for: services)
    }
    private lazy var inboxItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: InkGlyph.barImage("tray"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.notificationInbox?.open(from: self, profile: self.currentInboxProfile(), jobs: self, makeChat: self.makeChat)
        })
        item.accessibilityLabel = String(localized: "Inbox")
        item.accessibilityIdentifier = "jobs.inbox"
        DesktopBars.markThin(item)
        return item
    }()
    private var blueprintRows: [String: Blueprint] = [:]
    /// The count the folded "Show N Completed" row last drew (it keeps its identity, so a new count must reconfigure it).
    private var shownCompletedCount = 0

    init(store: JobsStore, scope: PagesScope, services: PagesServices?, makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.store = store
        self.scope = scope
        self.services = services
        self.makeChat = makeChat
        actions = JobActions(store: store)
        actions.services = services
        actions.makeChat = makeChat
        super.init(nibName: nil, bundle: nil)
        PageChrome.applyListHeader(to: self, title: String(localized: "Jobs"))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let compactScope = !DeviceWord.isMac && view.bounds.width < 445
        if scopeItem.compact != compactScope {
            scopeItem.compact = compactScope
            navigationItem.title = compactScope
                ? String(localized: "jobs.compact-title", defaultValue: "Jobs")
                : String(localized: "Jobs")
            updateScopeBar()
        }
        inkBotPlaceMacEmptyTitle()   // [mac] Stress test 2026-10-28 round 7: the title level with the detail placeholder's
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.panePage
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: makeLayout())
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = InkBotPalette.panePage
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .onDrag
        collectionView.accessibilityIdentifier = "jobs.list"
        view.addSubview(collectionView)
        ListBarAppearance.pinTitle(in: self, softEdgeAround: collectionView)   // owner 2026-11-01: every tab's top
        // [backdrop] Theme › App Background. [soft-cards] A group's title draws with a card's room on one: again as that flips.
        PageBackdrop.install(in: self, clearing: [collectionView]).onCardsChange = { [weak self] in
            BackdropCards.redraw(self?.dataSource)
            // [soft-cards] The first card one gap under the bar, as on every page (it began right at the bar's edge).
            if let self { BackdropCards.setTopRoom(BackdropCards.on(self) ? BackdropCards.topGap : 0, of: self.collectionView) }
        }
        notices = PageNoticeHost(in: view)
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.pulledToRefresh() }, for: .valueChanged)
        collectionView.inkBotInstallRefresh(refresh)
        searchCapsule = PageBarCapsule.search(on: self, page: "jobs", placeholder: String(localized: "Search Jobs"), updater: self)   // [morepages] §5
        configureDataSource()
        claimStore()
        slowClock.onSlow = { [weak self] in self?.setNeedsReload() }   // UX study #206
        actions.currentScope = { [weak self] in
            guard let self else { return PagesScope.all }
            return self.scope.effective(bots: self.services?.bots ?? [])
        }
        actions.onCreated = { [weak self] key in self?.showCreated(key) }
        scopeObserver = scope.observe { [weak self] next in self?.scopeChanged(next) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (vc: JobsViewController, _) in vc.reload(animated: false) }
        reload(animated: false)
    }

    /// The store's callbacks go to the Jobs page on screen ([customtabs] with the Jobs tab hidden, More opens a Jobs
    /// page of its own on the same store; as Kanban's `claimStore`).
    private func claimStore() {
        store.onChange = { [weak self] in self?.setNeedsReload() }
        store.onRefreshFailed = { [weak self] _ in
            guard let self, !self.store.loadInterrupted else { return }
            self.showRefreshFailure()
        }
    }

    private func showRefreshFailure() {
        guard observing, viewIfLoaded?.window != nil, presentedViewController == nil else { return }
        notices.show(String(localized: "Couldn’t Refresh"))
    }

    isolated deinit {
        minuteTimer?.invalidate()
        if let scopeObserver { scope.stopObserving(scopeObserver) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        installBarItemTips()   // [Mac UI check 2026-11-13] the bar's icon buttons name themselves under the pointer
        searchCapsule?.restoreIfTyped()   // [morepages]
        claimStore()
        if !observing { observing = true; store.noteAppear() }
        store.setScope(scope.effective(bots: services?.bots ?? []))
        refreshInbox()
        reload(animated: false)
        startMinuteClock()
        deselectOnReturn(animated)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if observing { observing = false; store.noteDisappear() }
        minuteTimer?.invalidate()
        minuteTimer = nil
    }

    private func deselectOnReturn(_ animated: Bool) {
        guard !paneKeepsSelection, let selected = collectionView.indexPathsForSelectedItems, !selected.isEmpty else { return }
        if let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in selected.forEach { self.collectionView.deselectItem(at: $0, animated: true) } })
        } else {
            selected.forEach { collectionView.deselectItem(at: $0, animated: animated) }
        }
    }

    // MARK: Scope

    /// Off screen (Artifacts changed the shared scope) nothing is read until Jobs shows again (`viewWillAppear`).
    private func scopeChanged(_ next: String) {
        guard viewIfLoaded?.window != nil else { return }
        store.setScope(scope.effective(bots: services?.bots ?? []))
        refreshInbox()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        reload(animated: false)
    }

    private func updateScopeBar() {
        let barExtras = notificationInbox != nil ? [inboxItem, addItem] : [addItem]
        scopeItem.update(scope: scope, bots: services?.bots ?? [], on: navigationItem, extra: barExtras, search: searchCapsule?.searchItem)
    }

    private func countText(shown: Int, total: Int) -> String? {
        // Section headers already carry counts. Keep the search result total.
        if UIDevice.current.userInterfaceIdiom == .phone && query.isEmpty { return nil }
        guard store.hasList, total > 0, !DeviceWord.isMac else { return nil }
        if query.isEmpty {
            return total == 1 ? String(localized: "1 job") : String(localized: "\(total) jobs")
        }
        return total == 1 ? String(localized: "\(shown) of 1 job") : String(localized: "\(shown) of \(total) jobs")
    }

    // MARK: Layout

    private func makeLayout() -> UICollectionViewLayout {
        let cards = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = .clear
            // item 15: Bots and Sessions dropped the line between rows (owner, 2026-10-27); Jobs matches, in both looks.
            config.showsSeparators = false
            let section = self?.dataSource?.sectionIdentifier(for: index)
            if case .group = section { config.headerMode = .supplementary }
            if section == .blueprints { config.headerMode = .supplementary }
            config.headerTopPadding = 0
            if UIDevice.current.userInterfaceIdiom == .phone {
                config.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.executionSwipe(path) }
            } else {
                config.leadingSwipeActionsConfigurationProvider = { [weak self] path in self?.executionSwipe(path) }
                config.trailingSwipeActionsConfigurationProvider = { [weak self] path in self?.trailingSwipe(path) }
            }
            config.springRows(in: self?.collectionView)
            let layout = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            layout.boundarySupplementaryItems.forEach { $0.pinToVisibleBounds = true }
            // [backdrop-cards] The jobs' groups and the blueprints; the count line and the notes stay on the picture.
            let carded: Bool = switch section { case .group?, .blueprints?: true; default: false }
            let onCards = carded && BackdropCards.on(self)
            let header = config.headerMode == .supplementary
            BackdropCards.card(layout, on: onCards, header: header,
                               width: environment.container.effectiveContentSize.width)
            // [soft-card-type] A folded or empty block is its title alone: no card under it.
            if onCards, (self?.collectionView.numberOfItems(inSection: index) ?? 1) == 0 {
                layout.decorationItems.removeAll()
                layout.contentInsets.bottom = header ? BackdropCards.pad : 0
            }
            return ScrollBarLane.keep(layout)
        }
        BackdropCards.register(in: cards)   // [backdrop-cards]
        return cards
    }

    func cardModel(_ job: CronJob, attention: JobAttention, now: Date, head: JSONValue? = nil) -> JobRowModel {
        // Running: a Run Now still out, the gateway has a run out (one the scheduler started included), or a bot is
        // still working on what the last run handed it.
        let running = store.showsRunning(job) || JobWords.isRunning(job)
        return JobRowModel(key: job.key, title: store.title(job),
                                        subtitle: JobWords.rowSchedule(job, now: now, running: running),
                                        failure: attention.failed && !running ? attention.failure : nil,
                                        running: running, paused: attention.section == .paused, overdue: attention.overdue != nil,
                                        wrapsSchedule: services?.account?.isOpenClaw == true,
                                        edge: JobWords.rowEdge(job, now: now, running: running),
                                        owner: job.owner, head: head)
    }

    private func configureDataSource() {
        let updateBackground: UICollectionViewCell.ConfigurationUpdateHandler = { cell, state in
            #if targetEnvironment(macCatalyst)
            if DeviceWord.isMac { cell.backgroundConfiguration = MacListFocus.background(cell, state); return }   // [mac] Stress test 2026-10-28 #54
            #endif
            if Theme.isDesktop { cell.backgroundConfiguration = DesktopLayout.rowBackground(state); return }   // [desktoplook2]
            var background = UIBackgroundConfiguration.clear()
            let pressed = state.isHighlighted || state.isSelected
            if UIDevice.current.userInterfaceIdiom == .phone {
                background.backgroundInsets = .init(top: 6, leading: ListGutter.side, bottom: 6, trailing: ListGutter.side)
                background.cornerRadius = 24
                background.backgroundColor = pressed ? InkBotPalette.cellPressed : InkBotPalette.panePage
            } else {
                background.backgroundColor = pressed ? InkBotPalette.cellPressed : .clear
            }
            cell.backgroundConfiguration = background
        }
        let jobCell = UICollectionView.CellRegistration<SoftCardListCell, String> { [weak self] cell, _, key in
            guard let self, let row = self.rows[key] else { return }
            let icon = self.store.job(key: key).map(ScheduleIcon.resolve) ?? .schedule
            if UIDevice.current.userInterfaceIdiom == .phone {
                let mark = min(InkBotFont.scaled(44), 55)
                let leading = InkBotSpacing.cardInset + mark + InkBotSpacing.itemGap
                SpringRowPan.identity(on: cell, leadingWidth: leading, time: nil, title: icon.title(row.title))
            }
            cell.contentConfiguration = UIHostingConfiguration {
                JobRowView(row: row, icon: icon, open: { [weak self] in
                    guard let self else { return }
                    self.collectionView.pressRow(at: self.dataSource.indexPath(for: .job(key)))
                })
            }.inkBotMargins()
            .margins(.all, 0)
            cell.accessibilityIdentifier = "job-row-\(key)"
            cell.configurationUpdateHandler = updateBackground
        }
        let completedCell = UICollectionView.CellRegistration<SoftCardListCell, Int> { cell, _, count in
            cell.contentConfiguration = UIHostingConfiguration { ShowCompletedRowView(count: count) }.inkBotMargins().margins(.all, 0)
            cell.accessibilityIdentifier = "jobs.show-completed"
            cell.configurationUpdateHandler = { cell, state in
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
        }
        let countCell = UICollectionView.CellRegistration<SoftCardListCell, String> { cell, _, text in
            cell.contentConfiguration = UIHostingConfiguration { PageCountView(text: text) }.inkBotMargins().margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let skeletonCell = UICollectionView.CellRegistration<SoftCardListCell, Int> { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { ProgressView().padding().accessibilityLabel("Loading") }.inkBotMargins().margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let slowCell = UICollectionView.CellRegistration<SoftCardListCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration {
                PageSlowNote(retry: { [weak self] in
                    guard let self else { return }
                    self.slowClock.restart()
                    self.reload(animated: false)
                    Task { await self.store.refresh() }
                }, identifier: "jobs.slow")
            }.inkBotMargins().margins(.all, 0)
            cell.backgroundConfiguration = .clear()
        }
        let emptyCell = UICollectionView.CellRegistration<SoftCardListCell, String> { cell, _, text in
            cell.contentConfiguration = UIHostingConfiguration { JobsEmptyNoteView(text: text) }.inkBotMargins().margins(.all, 0)
            cell.accessibilityIdentifier = "jobs.empty"
            cell.backgroundConfiguration = .clear()
        }
        let blueprintCell = UICollectionView.CellRegistration<SoftCardListCell, String> { [weak self] cell, _, key in
            guard let self, let blueprint = self.blueprintRows[key] else { return }
            cell.contentConfiguration = UIHostingConfiguration { BlueprintRowView(blueprint: blueprint) }.inkBotMargins().margins(.all, 0)
            cell.accessibilityIdentifier = "blueprint-row-\(key)"
            cell.configurationUpdateHandler = updateBackground
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, path in
            guard let self else { return }
            switch self.dataSource.sectionIdentifier(for: path.section) {
            case .group(let section)?: self.configureHeader(header, section)
            case .blueprints?: self.configureBlueprintsHeader(header)
            default: break
            }
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] cv, path, item in
            switch item {
            case .job(let key): return cv.dequeueConfiguredReusableCell(using: jobCell, for: path, item: key)
            case .showCompleted:
                let count = self?.sections.first { $0.0 == .completed }?.1.count ?? 0
                return cv.dequeueConfiguredReusableCell(using: completedCell, for: path, item: count)
            case .skeleton(let n): return cv.dequeueConfiguredReusableCell(using: skeletonCell, for: path, item: n)
            case .slow: return cv.dequeueConfiguredReusableCell(using: slowCell, for: path, item: item)
            case .count(let text): return cv.dequeueConfiguredReusableCell(using: countCell, for: path, item: text)
            case .emptyNote(let text): return cv.dequeueConfiguredReusableCell(using: emptyCell, for: path, item: text)
            case .blueprint(let key): return cv.dequeueConfiguredReusableCell(using: blueprintCell, for: path, item: key)
            }
        }
        dataSource.supplementaryViewProvider = { cv, _, path in cv.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    private func cell(for key: String) -> UIView? {
        guard let path = dataSource.indexPath(for: .job(key)) else { return nil }
        return collectionView.cellForItem(at: path)
    }

    // MARK: Reload

    private var reloadPending = false

    private func setNeedsReload() {
        guard isViewLoaded, !reloadPending else { return }
        reloadPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadPending = false
            self.reload(animated: self.view.window != nil)
        }
    }

    func reload(animated: Bool) {
        guard isViewLoaded else { return }
        let now = Date()
        let words = query.pgTrim.lowercased()
        let all = store.jobs
        let visible = words.isEmpty ? all : all.filter { job in
            let fields = [JobWords.jobTitle(job), store.title(job), job.prompt ?? "", job.scheduleDisplay ?? "",
                          job.schedule?.expr ?? "", job.deliver ?? ""]
            return fields.contains { $0.lowercased().contains(words) }
        }
        var grouped: [JobWords.Section: [String]] = [:]
        var nextRows: [String: JobRowModel] = [:]
        let bots = Dictionary((services?.bots ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for job in visible {
            let attention = store.attention(job, now: now)
            let section = attention.section
            grouped[section, default: []].append(job.key)
            nextRows[job.key] = cardModel(job, attention: attention, now: now, head: bots[job.owner]?.head)
        }
        sections = JobWords.Section.allCases.compactMap { section in grouped[section].map { (section, $0) } }
        // [jobs-badge] On screen, everything under Needs Attention has been seen (the tab's "When Seen" count), a search
        // or not: the list is the place the badge sends the person to.
        if observing { store.markAttentionSeen(now: now) }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !store.hasList && store.loading && skeleton.isShown {
            snapshot.appendSections([.skeleton])
            snapshot.appendItems([slowClock.slow ? .slow : .skeleton(0)], toSection: .skeleton)
        }
        slowClock.update(loading: !store.hasList && store.loading)
        let open = completedOpen || !words.isEmpty
        for (section, keys) in sections {
            snapshot.appendSections([.group(section)])
            if section == .completed && !open {
                snapshot.appendItems([.showCompleted], toSection: .group(section))
            } else {
                snapshot.appendItems(keys.map { .job($0) }, toSection: .group(section))
            }
        }
        if let count = countText(shown: visible.count, total: all.count), !visible.isEmpty {
            snapshot.appendSections([.count])
            snapshot.appendItems([.count(count)], toSection: .count)
        }
        // [jobs] Blueprints follow the jobs (and the search); with no jobs the "No Jobs" words sit above them.
        let blueprints = store.hasList ? store.blueprints.filter { JobBlueprints.matches($0, words) } : []
        if !blueprints.isEmpty {
            if visible.isEmpty && words.isEmpty {
                snapshot.appendSections([.empty])
                snapshot.appendItems([.emptyNote(emptyText(blueprints: true))], toSection: .empty)
            }
            snapshot.appendSections([.blueprints])
            snapshot.appendItems(blueprints.map { .blueprint($0.key) }, toSection: .blueprints)
        }
        let nextBlueprints = Dictionary(blueprints.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = snapshot.itemIdentifiers.compactMap { item -> Item? in
            guard case .job(let key) = item, let old = rows[key], old != nextRows[key] else { return nil }
            return item
        }
        changed += blueprints.compactMap { blueprint -> Item? in
            guard let old = blueprintRows[blueprint.key], old != blueprint else { return nil }
            return .blueprint(blueprint.key)
        }
        let completedCount = sections.first { $0.0 == .completed }?.1.count ?? 0
        if completedCount != shownCompletedCount, snapshot.itemIdentifiers.contains(.showCompleted) { changed.append(.showCompleted) }
        shownCompletedCount = completedCount
        blueprintRows = nextBlueprints
        rows = nextRows
        if !changed.isEmpty { snapshot.reconfigureItems(changed) }
        dataSource.apply(snapshot, animatingDifferences: animated && !InkBotMotion.reduced)
        remarkOnShow()   // [m9/ipad]
        refreshHeaders()
        addItem.isEnabled = !store.readOnlyGateway
        updateInboxItem()
        updateScopeBar()
        updateEmptyState(visibleCount: visible.count + blueprints.count)
        // [mac-audit G] Owner 2026-11-02 (Mac audit #18): no jobs at all and nothing narrowing the list (no search, All
        // Bots): All Bots and Search have nothing to act on and leave the bar. [Mac UI check 2026-11-13] Owner: one place
        // per action: while the state offers its New Job… button, + leaves the bar too; it comes back with the first job.
        if DeviceWord.isMac, emptyConfiguration != nil, query.pgTrim.isEmpty, scope.effective(bots: services?.bots ?? []) == PagesScope.all,
           searchCapsule?.isSearchShown != true {
            let offersButton = (emptyConfiguration as? UIContentUnavailableConfiguration)?.button != nil
            var items: [UIBarButtonItem] = offersButton ? [] : [addItem]
            if notificationInbox != nil { items.insert(inboxItem, at: 0) }
            if navigationItem.rightBarButtonItems ?? [] != items { navigationItem.rightBarButtonItems = items }
        }
        skeleton.update(waiting: !store.hasList && store.loading)
    }

    /// Section headers carry counts (and Completed's Hide): a snapshot never reconfigures them, so they are set again.
    private func refreshHeaders() {
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path)
                    as? UICollectionViewListCell,
                  let identifier = dataSource.sectionIdentifier(for: path.section) else { continue }
            if case .group(let section) = identifier { configureHeader(header, section) }
            if identifier == .blueprints { configureBlueprintsHeader(header) }
        }
    }

    private func configureBlueprintsHeader(_ header: UICollectionViewListCell) {
        let onCard = false   // [soft-card-type] the header stands outside its card
        header.contentConfiguration = UIHostingConfiguration {
            JobsPlainHeaderView(title: String(localized: "Blueprints"), count: blueprintRows.count, onCard: onCard)
        }.inkBotMargins().margins(.all, 0)
        header.backgroundConfiguration = .clear()
        header.accessibilityIdentifier = "jobs.section.Blueprints"
    }

    /// "Jobs run a prompt[ for {Bot}] on a schedule. \(DeviceWord.Tap) + to make one[, or start from a blueprint below]."
    private func emptyText(blueprints: Bool) -> String {
        let current = scope.effective(bots: services?.bots ?? [])
        let bot = current == PagesScope.all ? "" : String(localized: " for \(PagesNames.botName(current, bots: services?.bots ?? []))")
        let head = String(localized: "Jobs run a prompt\(bot) on a schedule.")
        // Audit 863 (08c-10): + is off while changes are: the words don't send you to it.
        if store.readOnlyGateway { return head + " " + JobsStore.readOnlyNotice }
        // [mac] Stress test 2026-10-28 round 8: the Mac's state has its New Job… button, so the words don't send you to +
        // (they wrapped to leave "make one." alone on a second line in both looks).
        if DeviceWord.isMac, !blueprints { return head }
        let tail: String = switch (DeviceWord.isMac, blueprints) {
        case (true, true): String(localized: "Click + to make one, or start from a blueprint below.")
        case (true, false): String(localized: "Click + to make one.")
        case (false, true): String(localized: "Tap + to make one, or start from a blueprint below.")
        case (false, false): String(localized: "Tap + to make one.")
        }
        return head + " " + tail
    }

    /// A job was made: its row is scrolled into view (when the page's bot shows it).
    private func showCreated(_ key: String?) {
        guard isViewLoaded, let key else { return }
        if navigationItem.searchController?.isActive == true { navigationItem.searchController?.isActive = false }
        reload(animated: false)
        guard let path = dataSource.indexPath(for: .job(key)) else { return }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: !InkBotMotion.reduced)
    }

    fileprivate func configureHeader(_ header: UICollectionViewListCell, _ section: JobWords.Section) {
        let keys = sections.first { $0.0 == section }?.1 ?? []
        // Snapshot the filtered rows, including their run identities, before asking to dismiss them.
        let failures = section == .needsAttention ? keys.compactMap { rows[$0]?.failure } : []
        let dismiss: (() -> Void)? = failures.isEmpty ? nil : { [weak self] in
            guard let self else { return }
            self.actions.confirmDismissal(failures, from: self)
        }
        let open = completedOpen || !query.isEmpty
        let toggle: (() -> Void)? = section == .completed && query.isEmpty ? { [weak self] in self?.toggleCompleted() } : nil
        let onCard = false   // [soft-card-type] the header stands outside its card
        header.contentConfiguration = UIHostingConfiguration {
            JobSectionHeaderView(section: section, count: keys.count, open: open, toggle: toggle, dismiss: dismiss, onCard: onCard)
        }.inkBotMargins().margins(.all, 0)
        header.backgroundConfiguration = .clear()
        header.accessibilityIdentifier = "jobs.section.\(section.rawValue)"
    }

    private func updateEmptyState(visibleCount: Int) {
        switch PageStates.listState(hasList: store.hasList, loading: store.loading, error: store.loadError,
                                    query: query, matches: visibleCount > 0) {
        case .content, .pending:
            emptyConfiguration = nil
        case .searchMiss(let words):
            emptyConfiguration = PageStates.searchMiss(words)
        case .failed(let reason):
            emptyConfiguration = PageStates.error(title: String(localized: "Couldn’t Load Jobs"), reason: reason) { [weak self] in
                Task { await self?.store.refresh() }
            }
        case .empty:
            var empty = PageStates.empty(symbol: "clock.arrow.circlepath", title: String(localized: "No Jobs"), text: emptyText(blueprints: false))
            // [mac] Stress test 2026-10-28 round 7: the words say + makes one but the state offered nothing to click,
            // where Kanban, Prompts and Commands each have their button. On the Mac it has a New Job… push button that
            // does what + does.
            if DeviceWord.isMac, !store.readOnlyGateway {
                var button = UIButton.Configuration.inkBotMacPush(or: .plain())
                button.title = String(localized: "New Job…")
                empty.button = button
                empty.buttonProperties.primaryAction = UIAction { [weak self] _ in
                    guard let self else { return }
                    self.actions.newJob(from: self)
                }
            }
            emptyConfiguration = empty
        }
    }

    private func toggleCompleted() {
        completedOpen.toggle()
        PagesHaptics.selection()
        reload(animated: true)
    }

    /// One shared timer at the top of each minute: "in 12 min" → "in 11 min" without a read.
    private func startMinuteClock() {
        minuteTimer?.invalidate()
        let now = Date()
        let next = Calendar.current.nextDate(after: now, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(60)
        let timer = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard AppVisibility.shared.isVisible else { return }
                self?.reload(animated: false)
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func pulledToRefresh() {
        let inbox = notificationInbox, profile = currentInboxProfile()
        pull.refresh(collectionView) { [weak self, store] in
            await store.refresh()
            if store.hasList, store.loadInterrupted { self?.showRefreshFailure() }
        } companion: { [weak self] in
            await inbox?.refresh(profile: profile)
            self?.updateInboxItem()
        }
    }

    // MARK: AI notifications

    var inboxUnreadCount: Int {
        notificationInbox?.unreadCount(profile: currentInboxProfile()) ?? 0
    }

    private func currentInboxProfile() -> String? {
        let effective = scope.effective(bots: services?.bots ?? [])
        return effective == PagesScope.all ? nil : effective
    }

    private func refreshInbox() {
        guard let inbox = notificationInbox else { return }
        let profile = currentInboxProfile()
        Task { [weak self] in
            await inbox.refresh(profile: profile, passive: true)
            self?.updateInboxItem()
        }
    }

    private func updateInboxItem() {
        let unread = inboxUnreadCount
        inboxItem.image = unread > 0 ? UIImage(systemName: "tray.full.fill") : InkGlyph.barImage("tray")
        inboxItem.accessibilityLabel = unread > 0 ? String(localized: "Inbox, \(unread) unread") : String(localized: "Inbox")
    }

    /// A global notification may belong to a bot outside the schedule list's current scope.
    /// Resolve it without changing that scope or selecting a namesake on another bot.
    func openInboxJob(_ run: CronInboxItem, from host: UIViewController) async -> Bool {
        guard let services, services.gateway === store.client, let nav = host.navigationController,
              let source = nav.topViewController, !run.jobId.isEmpty else { return false }
        let target: JobsViewController
        if store.scope == PagesScope.all || store.scope == run.profile {
            target = self
        } else {
            let scoped = JobsStore(client: store.client, account: store.account, directory: nil, scope: run.profile)
            scoped.readOnlyGateway = store.readOnlyGateway
            target = JobsViewController(store: scoped, scope: scope, services: services, makeChat: makeChat)
        }
        let key = run.profile + "|" + run.jobId
        if target.store.job(key: key) == nil { await target.store.refresh() }
        guard services.gateway === store.client, nav.topViewController === source, !Task.isCancelled,
              let job = target.store.job(key: key), job.owner == run.profile, job.id == run.jobId else { return false }
        target.openDetail(key, from: source)
        return true
    }

    // MARK: Search

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        searchCapsule?.updateSearchState()   // [morepages]
        guard text != query else { return }
        query = text
        reload(animated: false)
    }

    // MARK: Selection, menus, swipes

    private func job(at path: IndexPath) -> CronJob? {
        guard case .job(let key)? = dataSource.itemIdentifier(for: path) else { return nil }
        return store.job(key: key)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .showCompleted?:
            collectionView.deselectItem(at: indexPath, animated: false)
            toggleCompleted()
        case .job(let key)?:
            if UIDevice.current.userInterfaceIdiom == .phone {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
            openDetail(key, from: self)
        case .blueprint(let key)?:
            collectionView.deselectItem(at: indexPath, animated: true)
            if let blueprint = blueprintRows[key] {
                actions.startRecommendation(blueprint, from: self, sourceView: collectionView.cellForItem(at: indexPath))
            }
        default:
            collectionView.deselectItem(at: indexPath, animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .skeleton?, .slow?, .count?, .emptyNote?: return false
        default: return true
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard DeviceWord.isMac else { return true }
        return self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    // MARK: [m9/ipad] Two panes (App/Root/PaneRouter.swift)

    /// Two panes: the row of the job on show stays marked while the list shows, as on Bots and Sessions.
    private var paneKeepsSelection = false
    /// The job whose page the right pane shows (kept so the mark comes back after the list reloads).
    private var onShowKey: String?

    private func remarkOnShow() {
        if paneKeepsSelection { markOnShow(onShowKey, keepsSelection: true) }
    }

    /// Marks the row of the job whose page the right pane shows; nil clears it.
    func markOnShow(_ key: String?, keepsSelection: Bool) {
        paneKeepsSelection = keepsSelection
        onShowKey = keepsSelection ? key : nil
        guard isViewLoaded, dataSource != nil else { return }
        let path = key.flatMap { dataSource.indexPath(for: .job($0)) }
        for selected in collectionView.indexPathsForSelectedItems ?? [] where selected != path {
            collectionView.deselectItem(at: selected, animated: false)
        }
        if let path { collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
    }

    #if targetEnvironment(macCatalyst)
    /// [Mac AAA 2026-11-17] Owner's call Q3: ↑/↓ open the next or previous job beside the list, as Sessions' arrows
    /// open chats (`KeyCommands.walkList`): the jobs in the order the list shows them (a folded Completed left out).
    var walkOrder: [String] {
        guard isViewLoaded, dataSource != nil else { return [] }
        return dataSource.snapshot().itemIdentifiers.compactMap { if case .job(let key) = $0 { key } else { nil } }
    }

    /// The job whose page is open beside the list (nil: none).
    var walkCurrent: String? { paneKeepsSelection ? onShowKey : nil }

    /// Opens `key`'s page beside the list, as a click on its row, and brings its row into view (as Tasks does).
    func walkOpen(_ key: String) {
        openDetail(key)
        guard let path = dataSource.indexPath(for: .job(key)), let row = collectionView.layoutAttributesForItem(at: path) else { return }
        guard !collectionView.bounds.inset(by: collectionView.adjustedContentInset).contains(row.frame) else { return }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: !InkBotMotion.reduced)
    }
    #endif

    func listMenu(_ job: CronJob, from controller: UIViewController, source: @escaping () -> UIView?) -> UIMenu? {
        actions.menu(job, from: controller, source: source)
    }

    func openDetail(_ key: String) { openDetail(key, from: self) }

    // The task overview and the dedicated schedule list use the same detail
    // and store. Push on the list that was actually tapped, without an intermediate page.
    func openDetail(_ key: String, from source: UIViewController) {
        guard let navigation = source.navigationController, let services,
              store.job(key: key) != nil else { return }
        // An inbox read can outlive its originating detail, and two row taps
        // can land in one run loop. Only the current page can push a job.
        if UIDevice.current.userInterfaceIdiom == .phone, navigation.topViewController !== source { return }
        let detail = JobDetailViewController(jobKey: key, store: store, actions: actions, services: services, makeChat: makeChat)
        actions.onDeleted = { [weak detail] job in
            guard let detail, detail.jobKey == job.key, let nav = detail.navigationController,
                  nav.topViewController === detail else { return }
            if let root = MainTabController.current { root.leave(detail, animated: true) }
            else { nav.popViewController(animated: true) }
        }
        navigation.pushViewController(detail, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, let job = job(at: path) else { return nil }
        let key = job.key
        return UIContextMenuConfiguration(identifier: key as NSString, previewProvider: nil) { [weak self] _ in
            self?.rowMenu(key)
        }
    }

    private func rowMenu(_ key: String) -> UIMenu? {
        guard let job = store.job(key: key) else { return nil }
        return listMenu(job, from: self) { [weak self] in self?.cell(for: key) }
    }

    private func executionSwipe(_ path: IndexPath) -> UISwipeActionsConfiguration? {
        guard actions.canEdit, let job = job(at: path) else { return nil }
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone && (store.isBusy(job) || store.showsRunning(job) || JobWords.isRunning(job)) { return nil }
        let paused = JobActions.isPaused(job)
        let toggle = UIContextualAction(style: .normal, title: paused ? String(localized: "Resume") : String(localized: "Pause")) { [weak self] _, _, done in
            guard let self, self.actions.canEdit, let current = self.store.job(key: job.key),
                  !self.store.isBusy(current), !phone || (!self.store.showsRunning(current) && !JobWords.isRunning(current)),
                  JobActions.isPaused(current) == paused else { done(false); return }
            self.actions.togglePause(current, from: self)
            done(true)
        }
        toggle.image = UIImage(systemName: paused ? "play.fill" : "pause.fill")
        toggle.backgroundColor = InkBotPalette.actionOrange
        let run = UIContextualAction(style: .normal, title: String(localized: "Run")) { [weak self] _, _, done in
            guard let self, self.actions.canEdit, let current = self.store.job(key: job.key),
                  !self.store.isBusy(current), !phone || (!self.store.showsRunning(current) && !JobWords.isRunning(current)) else { done(false); return }
            self.actions.runNow(current, from: self)
            done(true)
        }
        run.image = UIImage(systemName: "bolt.fill")
        run.backgroundColor = InkBotPalette.actionBlue
        let config = UISwipeActionsConfiguration(actions: store.isBusy(job) ? [] : [toggle, run])
        config.performsFirstActionWithFullSwipe = !phone
        return config
    }

    private func trailingSwipe(_ path: IndexPath) -> UISwipeActionsConfiguration? {
        guard actions.canEdit, let job = job(at: path) else { return nil }
        let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, view, done in
            guard let self else { done(false); return }
            self.actions.delete(job, from: self, source: self.cell(for: job.key) ?? view)
            done(false)
        }
        delete.image = UIImage(systemName: "trash.fill")
        delete.backgroundColor = InkBotPalette.actionRed
        var trailing = [delete]
        if let failure = rows[job.key]?.failure {
            let dismiss = UIContextualAction(style: .normal, title: String(localized: "Dismiss")) { [weak self] _, _, done in
                self?.actions.setFailuresDismissed(true, for: [failure])
                done(true)
            }
            dismiss.image = UIImage(systemName: "checkmark")
            dismiss.backgroundColor = InkBotPalette.actionBlue
            trailing.append(dismiss)
        }
        let config = UISwipeActionsConfiguration(actions: trailing)
        config.performsFirstActionWithFullSwipe = false
        return config
    }
}
