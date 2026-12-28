import UIKit

/// A provider rail above the list. Searches start across the full catalog, without
/// changing the provider or scroll position the user was browsing.
final class ModelSheetViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate,
    UISearchResultsUpdating, EscapeCancelling {
    /// A plain controller around the table, so the error and empty states are reachable by VoiceOver (a table
    /// controller's content-unavailable view sits inside the table, which only exposes its rows).
    let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let context: ModelMenuContext
    private let onPick: (ModelChoice) -> Void
    private var initialQuery: String?
    /// [model-scope] What a pick changes, under the search field (`ModelPanelModel.switchScope`).
    private let scope: String

    /// `failed`: the details Show Details opens, and the line under the title (`ModelLoad.words`; nil = title alone).
    private enum State: Equatable { case loading, failed(String, words: String?), loaded }
    private var state: State = .loading
    private var models: [ModelChoice] = []
    private var sections: [ModelSection] = []
    private var query = ""
    private enum Source: Hashable {
        case favorites, recent, all, provider(String)
        var id: String {
            switch self {
            case .favorites: "models.favorites"
            case .recent: "models.recent"
            case .all: "models.all"
            case .provider(let slug): "models.provider." + slug
            }
        }
    }

    private var source: Source?
    private var browseSource: Source?
    private var offsets: [Source: CGFloat] = [:]
    private var groups: [(source: Source, section: ModelSection)] = []
    private let rail = UIScrollView()
    private let chips = UIStackView()
    private let chooser = UIButton(type: .system)
    private let filters = UIStackView()
    private let subscriptions: SubscriptionStore?
    private var onAccountChange: (() -> Void)?
    private var pendingAccount: String?
    private lazy var railHeight = rail.heightAnchor.constraint(equalToConstant: 0)
    private var selecting = false
    private var closing = false
    private var revealSelection = false
    private var loadTask: Task<Void, Never>?
    private var clearRefreshNotice: Task<Void, Never>?
    private var showsRefreshNotice = false
    private var positioned = false
    /// The sheet follows the connection while it is up (the web's `context.watch`): offline rows disable, stars stay.
    private var offlineWatch: Timer?
    private var prefsObservers: [NSObjectProtocol] = []
    private var mutatingPrefs = false
    private var shownOffline = false
    /// The width the status header was last sized at.
    private var headerWidth: CGFloat = 0
    /// [model-facts] Each row's context and price (`ModelPanelModel.rowFact`), worked out as its row first shows (the
    /// list prices are a large table) and kept until the catalog is read again. A model with neither keeps an empty entry.
    private var facts: [String: (text: String, spoken: String)?] = [:]
    private lazy var listedPrices = ModelsDevCache.shared.stored()
    private var anyPriceShown = false
    private let footNote = UILabel()
    private var footerWidth: CGFloat = 0

    private func fact(for model: ModelChoice) -> (text: String, spoken: String)? {
        if let known = facts[model.key] { return known }
        let found = ModelPanelModel.rowFact(model, options: context.options, listed: listedPrices)
        facts[model.key] = found
        if let found, found.text.contains("$"), !anyPriceShown {
            anyPriceShown = true
            DispatchQueue.main.async { [weak self] in self?.updateFootNote() }
        }
        return found
    }
    private lazy var refreshItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "arrow.clockwise"), primaryAction: UIAction { [weak self] _ in
            self?.load(refresh: true)
        })
        item.accessibilityLabel = String(localized: "Refresh Models")
        item.accessibilityIdentifier = "models.refresh"
        return item
    }()

    init(context: ModelMenuContext, query: String?, bot: String? = nil, subscriptions: SubscriptionStore? = nil, onPick: @escaping (ModelChoice) -> Void) {
        self.context = context
        self.subscriptions = subscriptions
        self.initialQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.scope = ModelPanelModel.switchScope(bot: bot)
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `bot`: the chat's bot's name, for where its own default is changed.
    static func make(context: ModelMenuContext, query: String? = nil, bot: String? = nil,
                     subscriptions: SubscriptionStore? = nil, fromPanel: Bool = false,
                     onAccountChange: (() -> Void)? = nil, onPick: @escaping (ModelChoice) -> Void) -> UINavigationController {
        let picker = ModelSheetViewController(context: context, query: query, bot: bot, subscriptions: subscriptions, onPick: onPick)
        picker.onAccountChange = onAccountChange
        let nav = MenusSheet.wrap(picker, title: String(localized: "All Models"))
        SheetStyle.prepareMacDismissal(nav)
        nav.sheetPresentationController?.selectedDetentIdentifier = .large
        let cancel = UIAction { [weak picker] _ in picker?.closePicker() }
        if fromPanel {
            let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), primaryAction: cancel)
            back.accessibilityLabel = String(localized: "Back")
            back.accessibilityIdentifier = "sheet.cancel"
            picker.navigationItem.inkBotPlaceFormClose(back)
        } else {
            let close = UIBarButtonItem.inkBotClose(DeviceWord.isMac ? .cancel : .close, action: cancel)
            close.accessibilityIdentifier = "sheet.cancel"
            picker.navigationItem.inkBotPlaceFormClose(close)
        }
        return nav
    }

    private func closePicker(then done: @escaping () -> Void = {}) {
        guard !closing else { return }
        closing = true
        isModalInPresentation = false
        navigationController?.isModalInPresentation = false
        MenusSheet.close(self, then: done)
    }

    override var keyCommands: [UIKeyCommand]? {
        guard selecting, !closing, navigationItem.searchController?.searchBar.searchTextField.markedTextRange == nil else {
            return super.keyCommands
        }
        return [.inkBotSheetEscape(#selector(stopWaiting))]
    }

    @objc private func stopWaiting() {
        guard selecting, navigationItem.searchController?.searchBar.searchTextField.markedTextRange == nil else { return }
        closePicker()
    }

    func escapeCancel() -> Bool {
        guard selecting else { return false }
        stopWaiting()
        return true
    }

    override func accessibilityPerformEscape() -> Bool {
        escapeCancel() || super.accessibilityPerformEscape()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.sheetPage
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)
        filters.axis = .vertical
        filters.translatesAutoresizingMaskIntoConstraints = false
        filters.isHidden = true
        view.addSubview(filters)
        filters.addArrangedSubview(rail)
        filters.addArrangedSubview(chooser)
        rail.accessibilityIdentifier = "models.providers"
        rail.showsHorizontalScrollIndicator = false
        rail.contentInsetAdjustmentBehavior = .never
        railHeight.isActive = true
        chips.spacing = dp(6)
        chips.alignment = .center
        chips.translatesAutoresizingMaskIntoConstraints = false
        rail.addSubview(chips)
        chooser.showsMenuAsPrimaryAction = true
        chooser.accessibilityIdentifier = "models.accounts"
        chooser.isHidden = true
        chooser.tintColor = ChatPalette.tintText
        chooser.titleLabel?.font = InkBotFont.preferred(.subheadline)
        chooser.titleLabel?.adjustsFontForContentSizeCategory = true
        chooser.titleLabel?.lineBreakMode = .byTruncatingMiddle
        chooser.setImage(UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(scale: .small)), for: .normal)
        let minimum = chooser.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44))
        minimum.priority = .defaultHigh
        minimum.isActive = true
        NSLayoutConstraint.activate([
            filters.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            filters.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            filters.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            chips.leadingAnchor.constraint(equalTo: rail.contentLayoutGuide.leadingAnchor, constant: dp(16)),
            chips.trailingAnchor.constraint(equalTo: rail.contentLayoutGuide.trailingAnchor, constant: -dp(16)),
            chips.topAnchor.constraint(equalTo: rail.contentLayoutGuide.topAnchor),
            chips.bottomAnchor.constraint(equalTo: rail.contentLayoutGuide.bottomAnchor),
            chips.heightAnchor.constraint(equalTo: rail.frameLayoutGuide.heightAnchor),
            tableView.topAnchor.constraint(equalTo: filters.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        view.accessibilityIdentifier = "models.sheet"
        tableView.backgroundColor = InkBotPalette.sheetPage
        tableView.register(ModelRowCell.self, forCellReuseIdentifier: ModelRowCell.reuse)
        tableView.register(MenusSkeletonCell.self, forCellReuseIdentifier: MenusSkeletonCell.reuse)
        tableView.register(MenusSectionHeader.self, forHeaderFooterViewReuseIdentifier: MenusSectionHeader.reuse)
        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.keyboardDismissMode = .onDrag
        navigationItem.rightBarButtonItem = refreshItem
        let search = MenusSheet.searchController(placeholder: String(localized: "Search All Models"), autocorrect: false, delegate: self)
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
        if let initialQuery, !initialQuery.isEmpty {
            search.searchBar.text = initialQuery
            query = initialQuery
        }
        updateOfflineHeader()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self, ThemeGenerationTrait.self]) { (sheet: ModelSheetViewController, _) in
            sheet.view.layoutIfNeeded()
            sheet.sizeHeader()
            if sheet.state == .loaded { sheet.updateRail(); sheet.tableView.reloadData() }
        }
        // The cached catalog paints at once (a second open shows rows instantly); a stale one is read again.
        if context.hasCatalog {
            models = context.models()
            state = .loaded
            rebuild()
        }
        load(refresh: false)
        // Refresh in place when synced favorites or provider visibility lists arrive while the sheet is open.
        let accountId = context.prefs.accountId
        prefsObservers = [
            NotificationCenter.default.addObserver(forName: ModelPrefs.didChange, object: nil, queue: .main) { [weak self] note in
                if let changed = note.userInfo?["accountId"] as? String, changed != accountId { return }
                MainActor.assumeIsolated {
                    guard let self, !self.mutatingPrefs, self.state == .loaded else { return }
                    self.rebuild()
                }
            },
            NotificationCenter.default.addObserver(forName: ProviderPrefsStore.didChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.state == .loaded else { return }
                    self.models = self.context.models()
                    self.facts = [:]
                    self.rebuild()
                }
            },
        ]
        // [model-facts] The list prices (models.dev, a day's copy on the phone) are read here too: until now only the
        // model panel and Model Prices asked for them, so a first open of this sheet had none to show.
        if listedPrices == nil {
            Task { [weak self] in
                guard let fresh = await ModelsDevCache.shared.load(), let self else { return }
                self.listedPrices = fresh
                self.facts = [:]
                if self.state == .loaded { self.tableView.reloadData() }
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        #if targetEnvironment(macCatalyst)
        SheetStyle.routeDismissal(of: self)
        subscriptions?.start()
        updateAccounts()
        #endif
        if let initialQuery, !initialQuery.isEmpty { MenusSheet.expand(self) }
        positionOnce()
        shownOffline = context.offline
        offlineWatch?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AppVisibility.shared.isVisible else { return }
                self.connectionChanged()
                self.updateAccounts()
            }
        }
        timer.tolerance = 0.4
        RunLoop.main.add(timer, forMode: .common)
        offlineWatch = timer
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        offlineWatch?.invalidate()
        offlineWatch = nil
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            closing = true
            #if targetEnvironment(macCatalyst)
            subscriptions?.stop()
            #endif
            loadTask?.cancel()
            clearRefreshNotice?.cancel()
            prefsObservers.forEach(NotificationCenter.default.removeObserver)
            prefsObservers = []
        }
    }

    private func connectionChanged() {
        let offline = context.offline
        guard offline != shownOffline else { return }
        shownOffline = offline
        updateOfflineHeader()
        tableView.reloadData()
    }

    // MARK: Loading

    private func load(refresh: Bool) {
        loadTask?.cancel()
        clearRefreshNotice?.cancel()
        showsRefreshNotice = false
        if models.isEmpty || refresh {
            if models.isEmpty { state = .loading }
            applyState()
        }
        updateOfflineHeader()
        refreshItem.isEnabled = false
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let rows = try await self.context.load(refresh: refresh)
                guard !Task.isCancelled else { return }
                self.models = rows
                self.facts = [:]   // [model-facts] prices may have come with this read
                self.state = .loaded
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                // With rows already shown, a failed refresh keeps them.
                // [m9/composer] The failure shows only after the second try (`ModelMenuContext.load`), in words.
                if self.models.isEmpty {
                    self.state = .failed(MenusError.details(error), words: ModelLoad.words(for: error, offline: self.context.offline))
                } else if refresh {
                    self.showsRefreshNotice = true
                    InkBotAnnounce.say(ModelLoad.savedModelsNotice)
                    self.clearRefreshNotice = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(5))
                        guard let self, !Task.isCancelled else { return }
                        self.showsRefreshNotice = false
                        self.updateOfflineHeader()
                    }
                }
            }
            self.refreshItem.isEnabled = !self.context.offline
            self.updateOfflineHeader()
            self.rebuild()
        }
    }

    private func updateOfflineHeader() {
        refreshItem.isEnabled = state != .loading && !context.offline
        // [m9/composer] While the list is being read (both tries) the sheet says so above its placeholder rows. Offline
        // says why the rows are greyed; the scope line says what a pick changes.
        let words = context.offline ? Self.offlineWords : state == .loading ? ModelLoad.loadingWords : nil
        let lines = UIStackView()
        lines.axis = .vertical
        lines.spacing = dp(2)
        if showsRefreshNotice {
            lines.addArrangedSubview(Self.headerLabel(ModelLoad.savedModelsNotice, id: "models.refresh-notice"))
        }
        if let words { lines.addArrangedSubview(Self.headerLabel(words, id: "models.status")) }
        // [model-facts] Owner 2026-11-10: the scope line sits at the list's foot, so the models start right under the
        // search field. With no list to stand under (loading, a failure, a search) it keeps its old place here.
        if !showsFoot { lines.addArrangedSubview(Self.headerLabel(scope, id: "models.scope")) }
        guard !lines.arrangedSubviews.isEmpty else {
            tableView.tableHeaderView = nil
            return
        }
        lines.translatesAutoresizingMaskIntoConstraints = false
        let header = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: dp(28)))
        header.addSubview(lines)
        NSLayoutConstraint.activate([
            lines.topAnchor.constraint(equalTo: header.topAnchor, constant: dp(4)),
            lines.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -dp(6)),
            lines.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: dp(20)),
            lines.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -dp(20)),
        ])
        tableView.tableHeaderView = header
        sizeHeader()
    }

    static let offlineWords = String(localized: "You’re offline. Models can be changed when you reconnect.")

    private static func headerLabel(_ text: String, id: String) -> UILabel {
        let label = UILabel()
        label.accessibilityIdentifier = id
        label.text = text
        label.font = InkBotFont.preferred(.footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = InkBotPalette.label2
        label.numberOfLines = 0
        label.accessibilityTraits = .staticText
        return label
    }

    /// The header is as tall as its lines at the table's width (they wrap at the largest text sizes).
    private func sizeHeader() {
        guard let header = tableView.tableHeaderView else { return }
        headerWidth = tableView.bounds.width
        let fitted = header.systemLayoutSizeFitting(CGSize(width: headerWidth, height: UIView.layoutFittingCompressedSize.height),
                                                    withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        header.frame = CGRect(x: 0, y: 0, width: headerWidth, height: ceil(fitted.height))
        tableView.tableHeaderView = header
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if revealSelection, rail.bounds.width > 0,
           let button = chips.arrangedSubviews.first(where: { $0.accessibilityIdentifier == source?.id }) {
            revealSelection = false
            rail.layoutIfNeeded()
            let x = button.convert(button.bounds, to: rail).midX - rail.bounds.width / 2
            rail.contentOffset.x = max(0, min(x, rail.contentSize.width - rail.bounds.width))
        }
        if tableView.tableHeaderView != nil, abs(tableView.bounds.width - headerWidth) > 0.5 { sizeHeader() }
        if tableView.tableFooterView != nil, abs(tableView.bounds.width - footerWidth) > 0.5 { sizeFooter() }
        if rowWidth > 0, abs(rowWidth - laidOutRowWidth) > 0.5 {
            let hadWidth = laidOutRowWidth > 0
            laidOutRowWidth = rowWidth
            // Reload on width changes, and on the first real width if rows were already drawn while `rowWidth <= 0`.
            if state == .loaded, hadWidth || !tableView.visibleCells.isEmpty { tableView.reloadData() }
        }
    }

    /// A row's width as the table lays it out (the inset list's margins off each side): a row whose name and fact
    /// don't fit side by side puts the fact under the name.
    private var rowWidth: CGFloat { tableView.bounds.width - tableView.layoutMargins.left - tableView.layoutMargins.right }
    private var laidOutRowWidth: CGFloat = 0

    /// The list's foot is up: models are listed and nothing is being searched for.
    private var showsFoot: Bool { state == .loaded && !sections.isEmpty && query.isEmpty }

    private func updateFootNote() {
        footNote.text = anyPriceShown ? scope + "\n" + ModelPanelModel.rowFactLegend : scope
        if tableView.tableFooterView != nil { sizeFooter() }
    }

    private func sizeFooter() {
        guard let footer = tableView.tableFooterView else { return }
        footerWidth = tableView.bounds.width
        let fitted = footer.systemLayoutSizeFitting(CGSize(width: footerWidth, height: UIView.layoutFittingCompressedSize.height),
                                                    withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        footer.frame = CGRect(x: 0, y: 0, width: footerWidth, height: ceil(fitted.height))
        tableView.tableFooterView = footer
    }

    // MARK: Sections

    private func buildSections() -> [ModelSection] {
        let current = context.current()
        let available = ModelSheetModel.pickerSections(models, query: query, current: current,
                                                       favorites: query.isEmpty ? context.sheetFavorites() : [],
                                                       recents: query.isEmpty ? context.input().recents : [])
        groups = available.map { section in
            if !section.provider.isEmpty { return (.provider(section.provider), section) }
            return (section.title == String(localized: "Favorites") ? .favorites : .recent, section)
        }
        if !query.isEmpty, !available.isEmpty {
            groups.insert((.all, ModelSection(provider: "", title: String(localized: "All"), models: available.flatMap(\.models))), at: 0)
        }
        let preferred: Source = query.isEmpty ? .provider(context.canonicalProvider(current.provider)) : .all
        if !groups.contains(where: { $0.source == source }) {
            source = groups.first(where: { $0.source == preferred })?.source ?? groups.first?.source
            pendingAccount = nil
        }
        updateRail()
        if source == .all { return available }
        return groups.filter { $0.source == source }.map(\.section)
    }

    private func updateRail() {
        filters.isHidden = groups.isEmpty
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var maxHeight: CGFloat = 0
        for (id, section) in groups {
            let selected = id == source
            let title: String
            switch section.provider {
            case "openai-codex", "codex": title = "ChatGPT"
            case "xai-oauth": title = "Grok"
            default: title = section.title
            }
            let count = section.models.count.formatted()
            let button = UIButton(type: .custom)
            let pill = UILabel()
            pill.isAccessibilityElement = false
            let text = NSMutableAttributedString(string: title, attributes: [
                .font: UIFont.menusFont(.subheadline, weight: selected ? .semibold : .medium),
                .foregroundColor: selected ? ChatPalette.tintText : ChatPalette.label2
            ])
            text.append(NSAttributedString(string: "  " + count, attributes: [
                .font: InkBotFont.preferred(.caption1), .foregroundColor: ChatPalette.label2
            ]))
            pill.attributedText = text
            pill.textAlignment = .center
            pill.backgroundColor = selected ? ChatPalette.tintFill.withAlphaComponent(0.12) : InkBotPalette.sheetCard
            let height = max(dp(34), ceil(pill.intrinsicContentSize.height) + dp(10))
            maxHeight = max(maxHeight, height + dp(10))
            pill.layer.cornerRadius = height / 2
            pill.clipsToBounds = true
            pill.layer.borderWidth = selected ? 1.5 : 0
            pill.layer.borderColor = ChatPalette.tint.resolvedColor(with: traitCollection).cgColor
            pill.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(pill)
            NSLayoutConstraint.activate([
                button.heightAnchor.constraint(equalToConstant: max(dp(44), height + dp(10))),
                button.widthAnchor.constraint(equalToConstant: ceil(pill.intrinsicContentSize.width) + dp(26)),
                pill.heightAnchor.constraint(equalToConstant: height),
                pill.widthAnchor.constraint(equalTo: button.widthAnchor),
                pill.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                pill.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
            button.accessibilityIdentifier = id.id
            button.accessibilityLabel = title
            button.accessibilityValue = count
            button.isSelected = selected
            button.addAction(UIAction { [weak self] _ in self?.choose(id) }, for: .primaryActionTriggered)
            chips.addArrangedSubview(button)
        }
        railHeight.constant = maxHeight
        updateAccounts()
        revealSelection = true
        view.setNeedsLayout()
    }

    private func choose(_ next: Source) {
        guard next != source, !selecting else { return }
        Haptics.play(.selection)
        if let source, query.isEmpty { offsets[source] = tableView.contentOffset.y + tableView.adjustedContentInset.top }
        pendingAccount = nil
        source = next
        positioned = true
        rebuild()
        restoreOffset()
    }

    private func restoreOffset() {
        tableView.layoutIfNeeded()
        let offset = query.isEmpty ? source.flatMap { offsets[$0] } ?? 0 : 0
        let top = -tableView.adjustedContentInset.top
        let bottom = tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom
        tableView.contentOffset.y = max(top, min(top + offset, bottom))
    }

    private func rebuild() {
        sections = buildSections()
        applyState()
    }

    /// This choice stays local until a model is tapped. Never guess an identity
    /// from row order, and never switch a different conversation or a bot default.
    private func updateAccounts() {
        guard case .provider(let provider) = source, let subscriptions,
              subscriptions.chat === context.chat, subscriptions.gateway != nil else {
            chooser.isHidden = true
            return
        }
        let rows = subscriptions.accounts.filter { $0.provider == provider && $0.accountID != nil }
        guard rows.count > 1 else { chooser.isHidden = true; return }
        chooser.isHidden = false
        let selected: SubscriptionAccount?
        if let pendingAccount {
            selected = rows.first { $0.id == pendingAccount }
        } else {
            selected = rows.first(where: \.isCurrent)
        }
        let title = selected?.subtitle ?? String(localized: "Switch account")
        chooser.setTitle(" " + title, for: .normal)
        chooser.accessibilityLabel = String(localized: "Account")
        chooser.accessibilityValue = title
        chooser.menu = UIMenu(children: rows.map { account in
            let allowed = account.isCurrent || subscriptions.canSwitch(account)
            let action = UIAction(title: account.subtitle, attributes: allowed ? [] : [.disabled],
                                  state: selected?.id == account.id ? .on : .off) { [weak self] _ in
                guard let self, !self.selecting, self.source == .provider(provider) else { return }
                self.pendingAccount = account.isCurrent ? nil : account.id
                self.updateAccounts()
                self.tableView.reloadData()
            }
            if !allowed { action.subtitle = subscriptions.switchHint(account) }
            return action
        })
    }

    private func applyState() {
        switch state {
        case .loading:
            contentUnavailableConfiguration = nil
            tableView.accessibilityLabel = String(localized: "Loading Models")
        case .failed(let reason, let words):
            // [glass-design] The sheets' one state: solid actions, never glass on the glass (GlassSheetKit).
            let retry = UIAction(title: String(localized: "Try Again")) { [weak self] _ in self?.load(refresh: true) }
            let details = UIAction(title: String(localized: "Show Details")) { [weak self] _ in
                self?.present(ChatErrorDetailsSheet.make(details: reason), animated: true)
            }
            contentUnavailableConfiguration = PageStates.sheetState(
                symbol: GlassSheetKit.designed ? "exclamationmark.triangle" : nil, title: ModelLoad.failureTitle, text: words,
                actions: [retry, details])
            tableView.accessibilityLabel = nil
        case .loaded:
            tableView.accessibilityLabel = nil
            if sections.isEmpty {
                // A search that found nothing reads like the system's own search (magnifier, spelling hint).
                if query.isEmpty {
                    // [glass-design] The sheets' one empty state (GlassSheetKit); off the iOS look, the title alone as before.
                    contentUnavailableConfiguration = PageStates.sheetState(
                        symbol: GlassSheetKit.designed ? "cpu" : nil, title: String(localized: "No Models Available"),
                        // Check Again, as the Commands sheet's empty list: nothing failed here to try again.
                        text: nil,
                        actions: GlassSheetKit.designed ? [UIAction(title: String(localized: "Check Again")) { [weak self] _ in self?.load(refresh: true) },
                                                           addProviderAction] : [])
                } else {
                    var config = UIContentUnavailableConfiguration.search().inkBotScaled()
                    config.text = String(localized: "No Results for “\(query)”")
                    contentUnavailableConfiguration = config
                }
            } else {
                contentUnavailableConfiguration = nil
            }
        }
        // [provider-add] Under the last provider's models (not while searching): Add Provider….
        let hadFoot = tableView.tableFooterView != nil
        if hadFoot != showsFoot {
            tableView.tableFooterView = showsFoot ? addProviderFooter : nil
        }
        if showsFoot { updateFootNote() }
        if hadFoot != showsFoot { updateOfflineHeader() }   // the scope line moves between the head and the foot
        tableView.reloadData()
        positionOnce()
    }

    /// [provider-add] Owner 2026-11-04 ("more easily add them"): the list closes and Settings › Providers opens with
    /// Add Provider over it; a provider added there is in this list the next time it opens.
    private lazy var addProviderAction = UIAction(title: String(localized: "Add Provider…"), image: UIImage(systemName: "plus")) { [weak self] _ in
        self?.openAddProvider()
    }

    private lazy var addProviderFooter: UIView = {
        var config = UIButton.Configuration.plain()
        config.title = String(localized: "Add Provider…")
        config.image = UIImage(systemName: "plus")
        config.imagePadding = 8
        config.contentInsets = NSDirectionalEdgeInsets(top: dp(10), leading: dp(20), bottom: dp(10), trailing: dp(20))
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = InkBotFont.preferred(.body)
            return attributes
        }
        let button = UIButton(configuration: config, primaryAction: addProviderAction).inkBotPad()
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = "models.add-provider"
        // [model-facts] Under Add Provider…, the scope line (and what the prices are, once a row shows one).
        footNote.accessibilityIdentifier = "models.scope"
        footNote.font = InkBotFont.preferred(.footnote)
        footNote.adjustsFontForContentSizeCategory = true
        footNote.textColor = InkBotPalette.label2
        footNote.numberOfLines = 0
        footNote.text = scope
        let footer = UIView(frame: CGRect(x: 0, y: 0, width: tableView.bounds.width, height: dp(96)))
        for v in [button, footNote] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            footer.addSubview(v)
        }
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: footer.topAnchor),
            button.leadingAnchor.constraint(equalTo: footer.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: footer.trailingAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(48)),
            footNote.topAnchor.constraint(equalTo: button.bottomAnchor, constant: dp(2)),
            footNote.leadingAnchor.constraint(equalTo: footer.leadingAnchor, constant: dp(20)),
            footNote.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -dp(20)),
            footNote.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -dp(16)),
        ])
        return footer
    }()

    private func openAddProvider() {
        let presenter = navigationController?.presentingViewController
        AppLog.note("chatui", "models: add provider")
        dismiss(animated: true) {
            guard let presenter else { return }
            ProviderAdd.openFromChat(from: presenter)
        }
    }

    private func positionOnce() {
        guard !positioned, state == .loaded, !sections.isEmpty, query.isEmpty, tableView.bounds.height > 0 else { return }
        positioned = true
        let current = context.current()
        guard let path = rowPath(current.key, provider: current.provider) else { return }
        tableView.scrollToRow(at: path, at: .none, animated: false)
    }

    // MARK: Search

    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text != query else { return }
        if query.isEmpty {
            browseSource = source
            if let source { offsets[source] = tableView.contentOffset.y + tableView.adjustedContentInset.top }
        }
        query = text
        source = query.isEmpty ? browseSource : .all
        pendingAccount = nil
        rebuild()
        restoreOffset()
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) { MenusSheet.expand(self) }

    // MARK: Table

    func numberOfSections(in tableView: UITableView) -> Int { state == .loading ? 1 : sections.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        state == .loading ? 5 : sections[section].models.count
    }

    private func heading(_ index: Int) -> String? {
        guard state == .loaded, sections.indices.contains(index) else { return nil }
        let section = sections[index]
        if source == .all { return section.title }
        guard !section.provider.isEmpty else { return nil }
        return PlanUsageMultiplier.basisLine(context.options?.row(matching: section.provider), models: section.models.map(\.id))
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        heading(section) == nil ? .leastNormalMagnitude : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let title = heading(section) else { return nil }
        let header = tableView.dequeueReusableHeaderFooterView(withIdentifier: MenusSectionHeader.reuse) as? MenusSectionHeader
        header?.configure(title)
        return header
    }

    // [glass] Rows keep a solid card while the sheet sits on glass.
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        cell.inkBotSolidOnGlass()
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if state == .loading {
            let cell = tableView.dequeueReusableCell(withIdentifier: MenusSkeletonCell.reuse, for: indexPath) as! MenusSkeletonCell
            cell.configure(fraction: [0.55, 0.67, 0.79, 0.55, 0.67][indexPath.row % 5])
            return cell
        }
        let section = sections[indexPath.section]
        let model = section.models[indexPath.row]
        let current = context.current()
        let cell = tableView.dequeueReusableCell(withIdentifier: ModelRowCell.reuse, for: indexPath) as! ModelRowCell
        let chip = PlanUsageMultiplier.chip(context.options?.row(matching: model.provider), model: model.id)
        cell.configure(model, subtitle: section.provider.isEmpty ? (model.providerName ?? model.provider) : nil,
                       fact: fact(for: model), usageChip: chip, rowWidth: rowWidth,
                       selected: pendingAccount == nil && model.id == current.id && model.provider == current.provider,
                       favorite: context.prefs.isFavorite(model), offline: context.offline)
        cell.onStar = { [weak self, weak cell] in
            guard let self, let cell else { return }
            self.toggleStar(model, from: cell, section: section.provider)
        }
        return cell
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        state == .loaded && !context.offline
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !closing, !selecting, state == .loaded, !context.offline,
              sections.indices.contains(indexPath.section), sections[indexPath.section].models.indices.contains(indexPath.row),
              navigationItem.searchController?.searchBar.searchTextField.markedTextRange == nil else { return }
        let model = sections[indexPath.section].models[indexPath.row]
        guard let pendingAccount else {
            let pick = onPick
            closePicker { pick(model) }
            return
        }
        guard let subscriptions, subscriptions.chat === context.chat, subscriptions.menus?.screen?.menus === subscriptions.menus,
              let account = subscriptions.accounts.first(where: { $0.id == pendingAccount && $0.provider == model.provider }) else {
            showSwitchFailure()
            return
        }
        selecting = true
        isModalInPresentation = true
        navigationController?.isModalInPresentation = true
        // Cancel leaves the picker; it does not undo a switch already sent.
        navigationItem.searchController?.searchBar.resignFirstResponder()
        filters.isUserInteractionEnabled = false
        tableView.isUserInteractionEnabled = false
        navigationItem.searchController?.searchBar.isUserInteractionEnabled = false
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: spinner)
        Task { [weak self] in
            let success = await subscriptions.select(account, model: model.id)
            guard let self, !closing, !isBeingDismissed, navigationController?.isBeingDismissed != true else { return }
            selecting = false
            isModalInPresentation = false
            navigationController?.isModalInPresentation = false
            filters.isUserInteractionEnabled = true
            tableView.isUserInteractionEnabled = true
            navigationItem.searchController?.searchBar.isUserInteractionEnabled = true
            navigationItem.rightBarButtonItem = refreshItem
            subscriptions.menus?.screen?.composer.refreshModelChip()
            subscriptions.menus?.screen?.refreshModelChrome()
            guard success else {
                if presentedViewController is UIAlertController { return }
                showSwitchFailure()
                return
            }
            let changed = onAccountChange
            closePicker { changed?() }
        }
    }

    private func showSwitchFailure() {
        pendingAccount = nil
        updateAccounts()
        tableView.reloadData()
        let text = String(localized: "Couldn’t verify the switch. Check the current account.")
        let alert = UIAlertController(title: text, message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        MenusSheet.top(self)?.present(alert, animated: true)
    }

    /// Starring a provider row changes the shortcut counts without reloading
    /// its table. A shortcut itself can disappear, including the very last one.
    private func toggleStar(_ model: ModelChoice, from cell: UITableViewCell, section provider: String) {
        Haptics.play(.selection)
        let before = cell.convert(cell.bounds, to: nil).minY
        mutatingPrefs = true
        context.prefs.toggleFavorite(provider: model.provider, model: model.id)
        mutatingPrefs = false
        let next = buildSections()
        if sections == next, let cell = cell as? ModelRowCell {
            cell.updateFavorite(context.prefs.isFavorite(model), model: model)
            return
        }
        sections = next
        applyState()
        if let path = rowPath(model.key, provider: provider) {
            tableView.inkBotHoldRow(at: path, onScreenAt: before)
        }
    }

    private func rowPath(_ key: String, provider: String) -> IndexPath? {
        for (index, section) in sections.enumerated() where section.provider == provider {
            if let row = section.models.firstIndex(where: { $0.key == key }) {
                return IndexPath(row: row, section: index)
            }
        }
        return nil
    }

    #if DEBUG
    /// The on-screen top of a model's row in a section (UI checks hold the starred row in place).
    func debugRowTop(_ key: String, provider: String) -> CGFloat? {
        guard let path = rowPath(key, provider: provider) else { return nil }
        return tableView.convert(tableView.rectForRow(at: path), to: nil).minY
    }
    #endif
}

/// A model row: its name (Body) with the provider under it in Favorites, and a 44 pt star button 6 pt from the
/// trailing edge.
/// [model-facts] Owner 2026-11-10 (design pick 3): the current model's checkmark has a column of its own at the leading
/// edge and its name is semibold (beside the star the two marks read as a pair); the row's context and price stand
/// before the star in Footnote label-2 ("1M · $5 / $25"); and the star stays entirely inside its row. At the accessibility
/// text sizes the fact joins the line under the name, so the name keeps the row's width.
final class ModelRowCell: UITableViewCell {
    static let reuse = "models.row"
    var onStar: (() -> Void)?

    private let title = UILabel()
    private let subtitle = UILabel()
    private let fact = UILabel()
    private let check = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)))
    private let star = UIButton(type: .system).inkBotPad()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        title.font = InkBotFont.preferred(.body)
        title.adjustsFontForContentSizeCategory = true
        title.numberOfLines = 0
        subtitle.font = InkBotFont.preferred(.subheadline)
        subtitle.isAccessibilityElement = false   // the name already speaks provider and cost
        subtitle.adjustsFontForContentSizeCategory = true
        subtitle.textColor = ChatPalette.label2
        subtitle.numberOfLines = 0
        let labels = UIStackView(arrangedSubviews: [title, subtitle])
        labels.axis = .vertical
        labels.spacing = dp(4)
        check.tintColor = ChatPalette.tint
        check.setContentHuggingPriority(.required, for: .horizontal)
        check.setContentCompressionResistancePriority(.required, for: .horizontal)
        check.isAccessibilityElement = false
        fact.font = InkBotFont.preferred(.footnote)
        fact.adjustsFontForContentSizeCategory = true
        fact.textColor = ChatPalette.label2
        fact.isAccessibilityElement = false
        fact.setContentHuggingPriority(.required, for: .horizontal)
        fact.setContentCompressionResistancePriority(.required, for: .horizontal)
        star.addAction(UIAction { [weak self] _ in self?.onStar?() }, for: .primaryActionTriggered)
        for v in [labels, check, fact, star] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }
        // Keep the star and row targets separate even at the smallest text size.
        NSLayoutConstraint.activate([
            labels.topAnchor.constraint(equalTo: contentView.topAnchor, constant: dp(10)),
            labels.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -dp(10)),
            check.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor, constant: -dp(4)),
            check.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            check.widthAnchor.constraint(equalToConstant: Self.checkColumn),
            labels.leadingAnchor.constraint(equalTo: check.trailingAnchor, constant: dp(6)),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: fact.leadingAnchor, constant: -dp(10)),
            fact.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            fact.trailingAnchor.constraint(equalTo: star.leadingAnchor, constant: -dp(2)),
            star.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -dp(6)),
            star.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            star.widthAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            star.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
            star.heightAnchor.constraint(lessThanOrEqualTo: contentView.heightAnchor),
            contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: dp(44)),
        ])
        check.contentMode = .center
        inkBotSolidOnGlass()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The checkmark's column: every name starts at the same place, checked or not.
    static let checkColumn: CGFloat = MacIdiom.pt(20)

    /// What a row's fixed parts take of its width: the margins, the checkmark's column, the gaps and the star.
    static let rowChrome: CGFloat = MacIdiom.pt(108)

    override func prepareForReuse() {
        super.prepareForReuse()
        title.preferredMaxLayoutWidth = 0
    }

    /// Single-line width of `text` in `font`, independent of any prior multiline layout on a reused label.
    private static func singleLineWidth(_ text: String, font: UIFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    func configure(_ model: ModelChoice, subtitle provider: String?, fact found: (text: String, spoken: String)? = nil,
                   usageChip: UsageMultiplierChip? = nil, rowWidth: CGFloat = 0, selected: Bool, favorite: Bool, offline: Bool) {
        let titleFont = selected ? InkBotFont.preferred(.headline) : UIFont.menusFont(.body, weight: .medium)
        let factFont = InkBotFont.preferred(.footnote)
        title.font = titleFont
        fact.font = factFont
        title.preferredMaxLayoutWidth = 0
        title.text = model.name
        fact.textColor = {
            switch usageChip {
            case .free: return ChatPalette.green
            case .multiplier(let value):
                switch PlanUsageMultiplier.tone(value) {
                case .high: return ChatPalette.red
                case .mid: return ChatPalette.orange
                case .low: return ChatPalette.label2
                }
            case nil: return ChatPalette.label2
            }
        }()
        // The fact stands beside the name only when both fit on one line; otherwise (a long name, the larger text
        // sizes) it joins the line under the name, so a name never wraps to make room for its price.
        // Measure single-line widths directly from the strings rather than `intrinsicContentSize`, which on a
        // multiline label can reflect a reused cell's previous layout width.
        let isAccessibility = UITraitCollection.current.preferredContentSizeCategory.isAccessibilityCategory
            || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let beside: Bool
        if let found, !isAccessibility {
            beside = rowWidth <= 0
                || Self.singleLineWidth(model.name, font: titleFont) + Self.singleLineWidth(found.text, font: factFont) + Self.rowChrome <= rowWidth
        } else {
            beside = false
        }
        let text = beside ? provider : [provider, found?.text].compactMap { $0 }.joined(separator: " · ").nilIfEmpty
        fact.text = beside ? found?.text : nil
        fact.isHidden = !beside
        title.textColor = offline ? ChatPalette.label2 : ChatPalette.label
        subtitle.text = text
        subtitle.isHidden = text == nil
        check.image = selected
            ? UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium))
            : ProviderLogo.image(provider: model.provider, modelId: model.id, size: Self.checkColumn, traits: traitCollection)
        updateFavorite(favorite, model: model)
        selectionStyle = offline ? .none : .default
        isAccessibilityElement = false
        title.accessibilityTraits = selected ? [.button, .selected] : .button
        accessibilityIdentifier = "models.row.\(model.provider)::\(model.id)"
        title.accessibilityLabel = model.name + (provider.map { ", \($0)" } ?? "") + (found.map { ", \($0.spoken)" } ?? "")
        title.accessibilityValue = selected ? String(localized: "Current") : nil
    }

    func updateFavorite(_ favorite: Bool, model: ModelChoice) {
        let symbol = favorite ? "star.fill" : "star"
        // Body-sized, so it grows with Dynamic Type (the 44 pt button stays the touch target).
        star.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)), for: .normal)
        // The theme's own colour, not a copy of the row's tint: a row built before it is on screen copied iOS's blue.
        star.tintColor = favorite ? ChatPalette.tint : ChatPalette.label2
        star.accessibilityLabel = String(localized: "Favorite \(model.name)")
        star.accessibilityTraits = favorite ? [.button, .selected] : .button
        star.accessibilityIdentifier = "models.star.\(model.provider)::\(model.id)"
    }
}
