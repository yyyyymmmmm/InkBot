import UIKit

// The chat screen's side of the activity stream (docs/spec/1x-activity.md): the shelf above the composer (§4–§7), the
// row input for the Tool Call Styles and After Reply › Hide (§10), the fold (fade in place, one removal, slide — never a
// height animation, owner on build 188), In Header's tappable status line and its live Steps sheet (§10.4), the
// complete step sheet (§12), Show / Hide Steps on a reply, and the goal's actions (§6.4). `ChatViewController` owns one
// and calls it at the places marked `[activity]`.

@MainActor final class ChatActivityController: NSObject {
    weak var chat: ChatViewController?
    let shelf = ActivityShelfView()
    private lazy var dismissView = ActivityShelfDismissView(shelf: shelf, transcript: chat?.tableView)
    private var shelfHeight: NSLayoutConstraint?
    /// The shelf's foot over what it sits on (`shelfGap`).
    private var shelfBottom: NSLayoutConstraint?
    private weak var queueCard: UIView?
    /// What the shelf sits on (its top is the shelf's bottom + the gap).
    private weak var shelfBase: UIView?
    /// The shelf's side constraints (constant = the composer row's side inset, so the column lines up).
    private var shelfSides: [NSLayoutConstraint] = []
    private var sideInset: CGFloat = ChatMetrics.composerSideDown
    private let statusTap = UIControl()
    var identityShowsWork = false {
        didSet { if identityShowsWork != oldValue { updateStatusTap() } }
    }
    private var installed = false
    private var attached = false
    private var settingsObserver: NSObjectProtocol?
    /// The shelf's height is changing: the transcript's rows on screen stay where they are (§7.3).
    private(set) var shelfChanging = false

    // Shelf state (screen-only)
    private var openPieces: Set<ShelfPieceKind> = []
    private struct WorkPhase: Equatable {
        let running: Bool
        let paused: Bool
        let turnAnchor: String?
    }
    private var lastWorkPhase: WorkPhase?
    private var activePlanIDs: [String] = []
    private var completionDismissal: Task<Void, Never>?
    private var selectedSubagent: String?
    private var steerDrafts: [String: String] = [:]
    private var steerFeedback: [String: SubagentsBody.Feedback] = [:]
    private var steerBusy: Set<String> = []
    /// The selected child as last seen live: its detail can stay a moment after it ends (while you type to it).
    private var selectedSnapshot: SubagentProgress?
    /// The selected child that ended and was announced (once).
    private var announcedEnd: String?
    /// Preview-only providers have no ActivityStore. Real chats keep acknowledgments in their account's store.
    private var readHelperFailures: Set<String> = []
    /// The last displayed unread snapshot; the ActivityStore owns its lifetime across turns and screens.
    private var unreadHelperFailures: [String: SubagentProgress] = [:]
    /// Terminal snapshots survive the roster's next message.start, so earlier batches keep their details.
    private var retainedHelpers: [String: SubagentProgress] = [:]
    private var retainedHelperTails: [String: SubagentTail] = [:]
    private weak var helperStatusSheet: HelperStatusSheetViewController?
    private weak var progressPage: WorkProgressPage?
    private var helperRequestID: String?
    private var helperSheetSelected: String?
    /// Inline `"<anchorId>|helpers"` row IDs on the latest turn that cover a live or failed helper; checked on scroll
    /// in O(visibleCells) so a scrolled-off helper line surfaces in the Activity pill without rebuilding the plan.
    private var trackedHelperAnchorRowIDs: Set<String> = []
    private var lastVisibleHelperAnchors: Set<String> = []
    /// A done goal or a finished Previous tasks list you hid from the shelf (memory only, while the app runs; no
    /// gateway call). Keyed by the bot, the goal's title and start, or the list's items.
    private static var hiddenPieces: Set<String> = []
    private lazy var subagentsBody = SubagentsBody()
    private lazy var tasksBody = TasksBody()
    private lazy var previousBody = TasksBody()
    private lazy var goalBody = GoalBody()
    /// [background] The chat's running background commands (`process.list`), the Background tasks chip's rows.
    private(set) var backgroundTasks: [BackgroundProcess] = []
    /// [background] The job whose detail page is open inside the Background card (nil: list view).
    private var selectedBackground: String?
    /// [background] Observed poll timing and output freshness per job id.
    private var backgroundTiming: [String: BackgroundTaskTiming] = [:]
    /// [background] The last raw output tail seen for each job, to detect live output updates across polls.
    private var backgroundLastTails: [String: String] = [:]
    /// [background] Commands whose Stop went out (their row says "Stopping…" until the list drops them).
    private var backgroundStopping: Set<String> = []
    private var backgroundPoll: Task<Void, Never>?
    private weak var backgroundSheet: BackgroundTasksSheet?
    private var jobFailures: [BackgroundProcess] = []
    private var jobDismissal: Task<Void, Never>?
    private var jobSucceeded = false
    private var jobBatchIncomplete = false
    private var foldedJob: WorkCapsule.Background = .none
    private var inlineJobIDs: Set<String> = []
    private lazy var backgroundBody: BackgroundTasksBody = {
        let body = BackgroundTasksBody()
        body.onSelect = { [weak self] id in
            guard let self else { return }
            self.selectedBackground = id
            self.updateShelf(animated: true)
            if id != nil { DispatchQueue.main.async { [weak self] in self?.revealSelectedBackground() } }
        }
        body.onStop = { [weak self] id in self?.confirmStopBackground(id) }
        return body
    }()
    /// [background] How often the list is read while a command runs or the bot works (the desktop's own 5 s).
    static let backgroundPollSeconds: Double = 5
    /// [v0.23.3] Unsettled `message_agent` deliveries from this bot (`bot_delivery.list`, Bot Chat only).
    private(set) var teammateWaits: [BotDeliveryRow] = []
    private var lastVisibleTeammates: [BotDeliveryRow] = []
    private var teammatesUnsupported = false
    private var teammatesAwaitingReady = false
    private var teammatesPoll: Task<Void, Never>?
    private lazy var teammatesBody: TeammateWaitsBody = {
        let body = TeammateWaitsBody()
        body.onOpen = { [weak self] target in
            self?.openTeammate(target)
        }
        body.onDismiss = { [weak self] id, state in
            self?.dismissTeammate(id, state: state)
        }
        return body
    }()

    // Steps (Hide fold, Show Steps)
    private var revealedFallback: Set<String> = []
    /// Replies whose steps were brought back (Show Steps): kept by the session while the app runs (§10.5).
    private var revealed: Set<String> {
        get { provider?.revealedSteps ?? revealedFallback }
        set { if let p = provider { p.revealedSteps = newValue } else { revealedFallback = newValue } }
    }
    private var folding: Set<String> = []
    /// Replies that turned done while on screen: their action row waits for the fold's removal (one motion).
    private var holdingActions: Set<String> = []
    private var workingSeen: Set<String> = []
    /// The fold whose one removal is next (its message id); until it lands, every apply notes where the rows were.
    private var foldPending: String?
    private var slideWanted = false
    private var flipFrames: [String: CGFloat]?
    private var revealPending: String?
    /// Content views a fold faded, with the cell and row they belong to: they come back only when the fold's removal
    /// lands, or at once if their cell went on to show another row (an unrelated apply never pops them back).
    private var faded: [(view: UIView, cell: ChatBaseCell, rowId: String)] = []
    // Generated images that wouldn't load (their rows are the link row until a retry).
    private var failedImages: Set<String> = []
    /// The open child last reported to the session (the tail read follows it, §4.4).
    private var reportedChild: String??
    private var inLayoutChange = false
    #if DEBUG
    /// Per-frame motion sampler for the UI tests (`-InkBotDebugMotionProbe YES`).
    private(set) var motionProbe: ActivityMotionProbe?
    #endif
    private weak var stepsSheet: StepsListViewController?
    private var stepsSheetMessage: String??
    private var stepsSheetRequest: String?
    private var openedPlanRequest: String?
    private weak var openStepDetail: StepDetailViewController?
    /// [browser] The browser chip's words (App/Browser/BrowserChatCard.swift), nil while the bot isn't browsing.
    var browserChip: (words: String, asking: Bool)? {
        didSet {
            if installed { updateShelf(animated: true) }
            chat?.onBrowserChipChanged?()
        }
    }
    /// [browser] The chip was tapped (opens Watch Browser).
    var onBrowserChip: (() -> Void)?
    /// [browser] The chat came on screen / left it.
    var onAttachedChange: ((Bool) -> Void)?
    /// [browser] The chat's running state or status changed.
    var onStateChange: (() -> Void)?
    /// [browser] The chat's browser card (kept as long as the screen).
    var browserCard: AnyObject?
    /// [phone-calls] The call chip's words (App/PhoneCalls/PhoneChatChip.swift), nil while this chat has no call on.
    var phoneChip: (words: String, asking: Bool)? { didSet { if installed { updateShelf(animated: true) } } }
    /// [phone-calls] The chip was tapped (opens the call sheet).
    var onPhoneChip: (() -> Void)?
    /// [phone-calls] The chat's call chip (kept as long as the screen).
    var phoneCard: AnyObject?

    init(chat: ChatViewController) {
        self.chat = chat
        super.init()
    }

    func uninstall() {
        resetPlanAcknowledgement()
        if DeviceWord.isMac { dismissView.removeFromSuperview() }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
            self.settingsObserver = nil
        }
        ActivityClock.shared.unsubscribe(self)
        backgroundPoll?.cancel()        // [background]
        backgroundPoll = nil
        teammatesPollToken = nil
        teammatesPoll?.cancel()
        teammatesPoll = nil
    }

    isolated deinit {
        uninstall()
    }

    var provider: ChatActivityProviding? { chat?.session as? ChatActivityProviding }

    // MARK: Install (viewDidLoad)

    /// `shelfBase`: the view the shelf sits on (integration: the voice memo notice, itself on the queue card; its top is
    /// the queue card's while collapsed). Nil = the queue card.
    func install(queueCard: UIView, statusAnchor: NSLayoutYAxisAnchor, shelfBase: UIView? = nil) {
        guard !installed, let chat else { return }
        installed = true
        self.queueCard = queueCard
        self.shelfBase = shelfBase ?? queueCard
        let view = chat.view!
        ActivityCells.register(in: chat.tableView)
        shelf.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(shelf, belowSubview: chat.composer)
        let height = shelf.heightAnchor.constraint(equalToConstant: 0)
        shelfHeight = height
        shelf.onMetricsChange = { [weak self] in self?.updateShelf(animated: false) }
        shelf.onToggle = { [weak self] in
            guard let self else { return }
            // [phone-calls] Owner 2026-11-21: one tap on the chat's call notice opens the call. With the pill folded
            // and the call its only current word, or the only thing that needs you, the tap goes straight there.
            if !self.shelf.expanded, self.openPieces.isEmpty, self.opensCallDirectly {
                self.onPhoneChip?()
                return
            }
            if self.shelf.showsWorkCapsule {
                if self.foldedJob == .failed { self.showJobFailures(); return }
                if self.foldedJob == .offline {
                    guard let chat = self.chat, let live = chat.session as? LiveChatSession,
                          chat.presentedViewController == nil else { return }
                    let alert = UIAlertController(title: String(localized: "Background connection lost"),
                                                  message: String(localized: "Reconnect to check the original tasks without restarting them."),
                                                  preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
                    alert.addAction(UIAlertAction(title: String(localized: "Reconnect"), style: .default) { [weak self, weak live] _ in
                        guard let live, let self, self.chat?.session as? LiveChatSession === live else { return }
                        if live.connection != .ready { live.reconnectNow() }
                        self.pollBackground()
                    })
                    chat.present(alert, animated: true)
                    return
                }
                if self.foldedJob == .finished { return }
            }
            if self.shelf.opensBackgroundSheet {
                self.openBackgroundTasks()
                return
            }
            if self.shelf.showsWorkCapsule, self.chat?.traitCollection.userInterfaceIdiom == .phone,
               self.shelf.visiblePieces.allSatisfy({ [.tasks, .previousTasks, .subagents, .background].contains($0.kind) }) {
                self.openWorkProgress()
                return
            }
            // A detail returns to the overview first. Folding never clears helper selection or drafts.
            if !self.openPieces.isEmpty {
                self.acknowledgeOpenHelperFailure()
                self.subagentsBody.endEditing(true)
                self.openPieces.removeAll()
            } else {
                self.shelf.expanded.toggle()
                if self.shelf.expanded {
                    if let urgent = self.shelf.summary.singleAttentionKind {
                        if urgent == .goal { self.openPieces = [.goal] }
                        if urgent == .teammates { self.openPieces = [.teammates] }
                        if urgent == .subagents {
                            self.openPieces = [.subagents]
                            self.selectedSubagent = self.unreadHelperFailures.values.sorted { $0.id < $1.id }.first?.id
                        }
                    } else if let only = self.shelf.directDetailKind {
                        self.openPieces = [only]
                    } else if self.shelf.visiblePieces.map(\.kind) == [.teammates] {
                        self.openPieces = [.teammates]
                    }
                }
            }
            self.updateShelf(animated: true)
        }
        // [collapse-all] The expanded header's trailing ⌃: straight back to the pill from any depth (a category's detail,
        // a helper's page under it). Reopening starts at the overview; Steer drafts are kept.
        shelf.onCollapseAll = { [weak self] in
            guard let self else { return }
            self.acknowledgeOpenHelperFailure()
            self.foldShelf()
            self.updateShelf(animated: true)
        }
        sideInset = chat.dockSideInset
        shelfSides = [shelf.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: sideInset),
                      view.trailingAnchor.constraint(equalTo: shelf.trailingAnchor, constant: sideInset)]
        let bottom = shelf.bottomAnchor.constraint(equalTo: (shelfBase ?? queueCard).topAnchor, constant: -shelfGap)
        shelfBottom = bottom
        NSLayoutConstraint.activate(shelfSides + [bottom, height])
        // In Header: the status line takes taps (a 44 pt area hugging the capsule; the capsule itself stays a picture).
        statusTap.translatesAutoresizingMaskIntoConstraints = false
        statusTap.isHidden = true
        statusTap.isAccessibilityElement = true
        statusTap.accessibilityTraits = .button
        statusTap.accessibilityIdentifier = "chat.status.steps"
        statusTap.addTarget(self, action: #selector(statusTapped), for: .touchUpInside)
        view.addSubview(statusTap)
        NSLayoutConstraint.activate([
            statusTap.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusTap.centerYAnchor.constraint(equalTo: statusAnchor, constant: dp(8)),
            statusTap.widthAnchor.constraint(equalToConstant: dp(260)),
            statusTap.heightAnchor.constraint(equalToConstant: dp(44)),
        ])
        settingsObserver = NotificationCenter.default.addObserver(forName: ToolCallSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        lastReportedTodos = provider?.activity.liveTodos
        provider?.onActivityChange = { [weak self] in self?.activityChanged() }
        updateShelf(animated: false)
        updateStatusTap()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "InkBotDebugMotionProbe") { motionProbe = ActivityMotionProbe(controller: self) }
        #endif
    }

    // MARK: Screen lifecycle

    func setAttached(_ on: Bool) {
        if attached && !on { acknowledgeOpenHelperFailure() }
        if !on { resetPlanAcknowledgement() }
        attached = on
        onAttachedChange?(on)       // [browser]
        reportVisibility(force: true)
        if on { updateShelf(animated: false) } else { ActivityClock.shared.unsubscribe(self) }
        if on { pollBackground() } else { backgroundPoll?.cancel(); backgroundPoll = nil }   // [background]
        if on {
            pollTeammates(immediate: true)
        } else {
            teammatesAwaitingReady = false
            teammatesPollToken = nil
            teammatesPoll?.cancel()
            teammatesPoll = nil
        }
        #if DEBUG
        if on { motionProbe?.start() } else { motionProbe?.stop() }
        #endif
    }

    /// Tells the session whether the chat shows and which child's detail is open (the polls and the tail follow).
    private func reportVisibility(force: Bool = false) {
        let child = attached ? openChild : nil
        guard force || reportedChild != .some(child) else { return }
        reportedChild = .some(child)
        provider?.setActivityVisible(attached, openSubagent: child)
    }

    /// The open page's child while it runs (a finished one's output stays as last read; its tail isn't polled).
    private var openChild: String? {
        let live = { (id: String?) -> String? in
            guard let id, self.provider?.activity.subagents.first(where: { $0.id == id })?.isLive == true else { return nil }
            return id
        }
        if let page = progressPage { return live(page.selected) }
        if helperStatusSheet?.isVisible == true { return live(helperSheetSelected) }
        if openPieces.contains(.subagents), let sel = live(selectedSubagent) { return sel }
        // [mac-layout] Or the helper open in the inspector's Helpers tab, while it shows.
        if helpersPanel?.viewIfLoaded?.window != nil { return live(panelSelected) }
        return nil
    }

    /// `isRunning` / connection / status words changed.
    func stateChanged() {
        onStateChange?()            // [browser] the card leaves once the turn is over
        updateStatusTap()
        updateShelf(animated: true)
        refreshStepsSheet()
        pollBackground()            // [background] a turn that starts may start a command; one that ends may leave one
        let readyNow = (chat?.session as? LiveChatSession)?.connection == .ready
        pollTeammates(immediate: readyNow && teammatesAwaitingReady)
    }

    // MARK: Waiting on teammates [v0.23.3]

    private var teammatesPollToken: UUID?

    private func dismissTeammate(_ id: String, state: BotDeliveryState) {
        TeammateWaitsStore.shared.dismiss(id, state: state)
        collapseShelfIfTeammatesCleared()
        updateShelf(animated: true)
    }

    private func dismissAllTeammates(_ rows: [BotDeliveryRow]) {
        TeammateWaitsStore.shared.dismissAll(rows)
        collapseShelfIfTeammatesCleared()
        updateShelf(animated: true)
    }

    private func collapseShelfIfTeammatesCleared() {
        let remaining = TeammateWaitsStore.shared.visible(teammateWaits, now: Date().timeIntervalSince1970)
        guard remaining.isEmpty else { return }
        openPieces.remove(.teammates)
        if shelf.visiblePieces.allSatisfy({ $0.kind == .teammates }) {
            shelf.expanded = false
        }
    }

    /// Jumps to a teammate's Bot Chat from the Waiting on teammates card without forcing the keyboard open over
    /// a pending approval or clarify prompt, and without stacking duplicate chats on single-pane navigation.
    private func openTeammate(_ target: String) {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        openPieces.removeAll()
        shelf.expanded = false
        updateShelf(animated: true)

        guard let root = chat?.view.window.flatMap(AppRoot.tabs) ?? MainTabController.current else { return }
        let bots = root.services.bots
        let resolved = bots.first(where: { $0.id == trimmed })?.id
            ?? bots.first(where: { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame })?.id
            ?? trimmed

        if let live = chat?.session as? LiveChatSession, live.isBotChat,
           (live.profile.isEmpty ? "default" : live.profile) == resolved {
            return
        }

        if let botsTab = root.controller(for: .bots) {
            if root.selectedViewController !== botsTab {
                #if targetEnvironment(macCatalyst)
                if let split = root.split {
                    split.switchPlace(to: botsTab) { root.pick(botsTab) }
                } else {
                    root.pick(botsTab)
                }
                #else
                root.pick(botsTab)
                #endif
            }
        } else {
            root.select(.bots)
        }

        if root.split?.isDouble != true,
           let stack = root.listStack(.bots),
           let existing = stack.viewControllers.reversed().first(where: {
               guard let vc = $0 as? ChatViewController,
                     let live = vc.session as? LiveChatSession, live.isBotChat else { return false }
               return (live.profile.isEmpty ? "default" : live.profile) == resolved
           }) {
            stack.popToViewController(existing, animated: true)
            return
        }
        root.botsViewController.open(resolved)
    }

    /// Polls `bot_delivery.list` every 5 s while a Bot Chat is visible; stops permanently for this screen if the gateway
    /// responds `-32601` (older Hermes). When `immediate` is true (e.g. returning from a teammate's chat or finishing
    /// reconnect), restarts a sleeping poll so changes clear right away instead of waiting up to 5 s.
    private func pollTeammates(immediate: Bool = false) {
        guard attached, !teammatesUnsupported,
              let live = chat?.session as? LiveChatSession, live.isBotChat else { return }
        if teammatesPoll != nil {
            guard immediate else { return }
            teammatesPollToken = nil
            teammatesPoll?.cancel()
            teammatesPoll = nil
        }
        let profile = live.profile.isEmpty ? "default" : live.profile
        let token = UUID()
        teammatesPollToken = token
        teammatesPoll = Task { [weak self, weak live] in
            var first = true
            while !Task.isCancelled {
                if !first {
                    let idle = self?.teammateWaits.isEmpty ?? true
                    let wait: Duration = idle ? .seconds(30) : .seconds(Self.backgroundPollSeconds)
                    await PowerPolls.wait(wait, floor: .zero)
                }
                first = false
                guard !Task.isCancelled, let live,
                      let attached = self?.attached, attached,
                      self?.teammatesPollToken == token else { break }
                guard live.connection == .ready else {
                    self?.teammatesAwaitingReady = true
                    continue
                }
                self?.teammatesAwaitingReady = false
                do {
                    let result = try await TeammateWaitsAPI.list(client: live.client, profile: profile)
                    guard !Task.isCancelled, let self, self.teammatesPollToken == token else { break }
                    switch result {
                    case .unsupported:
                        self.teammatesUnsupported = true
                        if !self.teammateWaits.isEmpty {
                            self.teammateWaits = []
                            self.lastVisibleTeammates = []
                            self.updateShelf(animated: true)
                        }
                        self.teammatesPoll = nil
                        self.teammatesPollToken = nil
                        return
                    case .rows(let rows):
                        let visible = TeammateWaitsStore.shared.visible(rows, now: Date().timeIntervalSince1970)
                        if rows != self.teammateWaits || visible != self.lastVisibleTeammates {
                            self.teammateWaits = rows
                            self.lastVisibleTeammates = visible
                            self.updateShelf(animated: true)
                        }
                    }
                } catch {
                    // Keep last known deliveries on transient read failure (teammate-waits.tsx).
                }
            }
            if self?.teammatesPollToken == token {
                self?.teammatesPoll = nil
                self?.teammatesPollToken = nil
            }
        }
    }

    // MARK: Background tasks [background]

    /// Reads the chat's running commands now, then every 5 s while one runs or the bot works; stops when neither (the
    /// next turn starts it again). Only while the chat shows. An older Hermes without `process.list` never asks again.
    private func pollBackground() {
        guard attached, backgroundPoll == nil, let live = chat?.session as? LiveChatSession, live.offersRunningCommands else { return }
        backgroundPoll = Task { [weak self, weak live] in
            var first = true
            while !Task.isCancelled {
                if !first { await PowerPolls.wait(.seconds(Self.backgroundPollSeconds), floor: .zero) }
                first = false
                guard !Task.isCancelled, let live, live.offersRunningCommands else { break }
                let list = await live.commandSnapshot()
                guard !Task.isCancelled, let self else { return }
                guard self.chat?.session as? LiveChatSession === live else { break }
                if let list { self.showBackground(list) }
                guard !self.backgroundTasks.isEmpty || live.isRunning else { break }
            }
            self?.backgroundPoll = nil
        }
    }

    private func showJobFailures() {
        guard let chat, chat.presentedViewController == nil, !jobFailures.isEmpty else { return }
        let failures = jobFailures
        let text = failures.map { job in
            guard let code = job.exitCode else { return job.activityPurpose }
            return job.activityPurpose + " · " + String(localized: "Exit code: \(code)")
        }.joined(separator: "\n")
        let alert = UIAlertController(title: String(localized: "Background task failed"), message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Dismiss"), style: .default) { [weak self] _ in
            self?.jobFailures.removeAll { failures.contains($0) }
            self?.updateShelf(animated: true)
        })
        chat.present(alert, animated: true)
    }

    // Only acknowledge transitions observed in this chat. Absence, cancellation and missing
    // exit codes are not proof of success; never replay old exits from the gateway history.
    private func recordJobExits(_ snapshot: [BackgroundProcess], running: Set<String>) {
        if !running.isEmpty {
            jobSucceeded = false
            jobDismissal?.cancel()
            jobDismissal = nil
        }
        guard !backgroundTasks.isEmpty else { jobBatchIncomplete = false; return }
        for old in backgroundTasks where !running.contains(old.id) {
            guard !backgroundStopping.contains(old.id),
                  let result = snapshot.first(where: { $0.id == old.id && $0.startedAt == old.startedAt }),
                  result.status == "exited" || result.status == "failed" || result.status == "completed" else {
                jobBatchIncomplete = true
                continue
            }
            if result.status == "failed" || (result.exitCode ?? 0) != 0 {
                var failure = old
                failure.exitCode = result.exitCode
                failure.status = result.status
                jobFailures.append(failure)
                jobBatchIncomplete = true
            } else if result.exitCode == nil { jobBatchIncomplete = true }
        }
        guard running.isEmpty, !jobBatchIncomplete, jobFailures.isEmpty, attached,
              shelf.showsWorkCapsule, !shelf.expanded, case .running = foldedJob else { return }
        jobSucceeded = true
        jobDismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(970)) } catch { return }
            self?.jobSucceeded = false
            self?.jobDismissal = nil
            self?.updateShelf(animated: true)
        }
    }

    private func showBackground(_ fetched: [BackgroundProcess]) {
        guard let chat else { return }
        // Each job is named by the bot's own words before the call that started it, read from this chat's transcript
        // (its newest 300 messages: a job started further back is named from its command).
        let messages = Array(chat.session.messages.suffix(300))
        let now = Date().timeIntervalSince1970
        let list = fetched.filter(\.isRunning).map { job -> BackgroundProcess in
            var job = job
            if let matched = BackgroundJobWords.match(for: job.command, in: messages) {
                job.botWords = matched.botWords
                job.fullBotWords = matched.fullBotWords
                job.botNote = matched.botNote
                job.fullCommand = matched.fullCommand
            }
            return job
        }
        let ids = Set(list.map(\.id))
        recordJobExits(fetched, running: ids)
        var freshnessChanged = false
        for job in list {
            let priorTail = backgroundLastTails[job.id]
            let priorChanged = backgroundTiming[job.id]?.outputChangedAt
            let changedAt: Double?
            if let serverAt = job.lastOutputAt {
                changedAt = serverAt
            } else if let priorTail, job.tail != priorTail, !job.tail.isEmpty {
                changedAt = now
            } else {
                changedAt = priorChanged
            }
            if changedAt != priorChanged { freshnessChanged = true }
            backgroundLastTails[job.id] = job.tail
            backgroundTiming[job.id] = BackgroundTaskTiming(observedAt: now, outputChangedAt: changedAt)
        }
        backgroundLastTails = backgroundLastTails.filter { ids.contains($0.key) }
        backgroundTiming = backgroundTiming.filter { ids.contains($0.key) }
        backgroundStopping.formIntersection(ids)
        if let sel = selectedBackground, !ids.contains(sel) { selectedBackground = nil }
        if let live = chat.session as? LiveChatSession, let store = provider?.activityStore,
           let rid = provider?.activityRuntimeId ?? live.runtimeSessionId {
            // The Bots and Sessions rows say Working… while it runs, after the chat closes too (the stale check
            // drops it once the gateway no longer counts it).
            store.setProcessClaims(runtimeId: rid, profile: live.profile, storedId: live.storedSessionId,
                                   list.map { ProcessClaim(id: $0.id, running: true) })
        }
        guard list != backgroundTasks || freshnessChanged else { return }
        if backgroundTasks.count != list.count, !list.isEmpty || !backgroundTasks.isEmpty {
            AppLog.trace("jobs", "background tasks on screen: \(backgroundTasks.count) -> \(list.count)")
        }
        backgroundTasks = list
        refreshBackgroundSheet()
        updateShelf(animated: true)
    }

    func backgroundAction() -> UIAction? {
        guard !backgroundTasks.isEmpty, chat?.traitCollection.userInterfaceIdiom == .phone else { return nil }
        let item = UIAction(title: String(localized: "Background Tasks"), image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
            self?.openBackgroundTasks()
        }
        item.accessibilityIdentifier = "chat.more.background"
        return item
    }

    private func openBackgroundTasks() {
        guard let chat, chat.presentedViewController == nil, !backgroundTasks.isEmpty else { return }
        let panel = BackgroundTasksSheet(style: .insetGrouped)
        panel.onStop = { [weak self] id in self?.confirmStopBackground(id) }
        let navigation = ChatSheet.wrap(panel, title: String(localized: "Background Tasks"))
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        backgroundSheet = panel
        refreshBackgroundSheet()
        chat.present(navigation, animated: true)
    }

    private func refreshBackgroundSheet() {
        backgroundSheet?.update(backgroundTasks, stopping: backgroundStopping, timing: backgroundTiming)
    }

    private func confirmStopBackground(_ id: String) {
        guard let chat, let live = chat.session as? LiveChatSession,
              let job = backgroundTasks.first(where: { $0.id == id }), !backgroundStopping.contains(id) else { return }
        let host = backgroundSheet?.navigationController?.topViewController ?? chat
        guard host.presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Stop this background task?"),
                                      message: job.activityPurpose + "\n" + String(localized: "Only this task will stop."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Stop Task"), style: .destructive) { [weak self, weak live] _ in
            guard let self, let live, self.chat?.session as? LiveChatSession === live,
                  self.backgroundTasks.contains(where: { $0.id == id && $0.startedAt == job.startedAt }) else { return }
            self.stopBackground(id)
        })
        host.present(alert, animated: true)
    }

    /// Stop Task: `process.kill` for that one command; the turn and the others keep running.
    private func stopBackground(_ id: String) {
        guard let live = chat?.session as? LiveChatSession, backgroundStopping.insert(id).inserted else { return }
        Haptics.play(.selection)
        refreshBackgroundSheet()
        updateShelf(animated: true)
        Task { [weak self] in
            do {
                try await live.stopCommand(id)
            } catch {
                guard let self, let chat = self.chat, chat.session as? LiveChatSession === live else { return }
                self.backgroundStopping.remove(id)
                self.refreshBackgroundSheet()
                let host = self.backgroundSheet?.navigationController?.topViewController ?? chat
                FailureAlert.present(title: String(localized: "Couldn’t Stop the Task"), reason: MenusError.text(error), from: host)
            }
            if let list = await live.commandSnapshot(), self?.chat?.session as? LiveChatSession === live {
                self?.showBackground(list)
            }
            self?.updateShelf(animated: true)
        }
    }

    /// The session's rows changed.
    func sessionChanged() {
        refreshStepsSheet()
        openStepDetail?.refresh()
        refreshHelperStatusSheet()
        guard let chat, let provider else { return }
        let a = provider.activity
        if a.hasLiveSubagents || !a.unreadHelperFailures.isEmpty || !unreadHelperFailures.isEmpty
            || (!shelf.work.isEmpty && workPhase(chat, provider) != lastWorkPhase) {
            updateShelf(animated: true)
        }
    }

    private func visibleJobIDs(in chat: ChatViewController) -> Set<String> {
        guard !backgroundTasks.isEmpty, chat.traitCollection.userInterfaceIdiom == .phone, chat.session.isRunning,
              let paths = chat.tableView.indexPathsForVisibleRows else { return [] }
        var matches: Set<String> = []
        for path in paths where chat.rows.indices.contains(path.row) {
            guard case .toolRun(let run) = chat.rows[path.row].kind, run.live else { continue }
            for call in run.tools.suffix(4) where call.state == .running {
                if let id = BackgroundProcess.inlineID(call) { matches.insert(id) }
            }
        }
        return matches
    }

    /// Keep independent jobs and unread failures reachable outside the transcript.
    func viewportChanged() {
        guard installed, !shelfChanging, !trackedHelperAnchorRowIDs.isEmpty || !backgroundTasks.isEmpty,
              let chat, chat.view.window != nil else { return }
        if inlineJobIDs != visibleJobIDs(in: chat) {
            updateShelf(animated: true)
            return
        }
        guard !trackedHelperAnchorRowIDs.isEmpty else { return }
        let visible = Set(chat.tableView.visibleCells.compactMap { ($0 as? ChatBaseCell)?.rowId })
        guard !visible.isEmpty else { return }
        let shown = trackedHelperAnchorRowIDs.intersection(visible)
        guard shown != lastVisibleHelperAnchors else { return }
        updateShelf(animated: true)
    }

    private var lastReportedTodos: [TodoItem]?
    private var checklist: [TodoItem]?
    private var checklistSummary: String?
    private var checklistFocus: String?

    /// Transcript deltas usually share the same immutable task array.
    private func planSummary(_ items: [TodoItem]?) -> String? {
        if items != checklist {
            checklist = items
            checklistSummary = TurnPlan.summary(items)
            checklistFocus = items?.first(where: { $0.status == .inProgress })?.content
        }
        return checklistSummary
    }

    private func activityChanged() {
        guard let chat else { return }
        let previous = lastCardKey
        updateShelf(animated: true)
        // A checklist can arrive before the first assistant delta. Refresh just the tail
        // even if there was no change to the transcript or the helper roster.
        let todos = provider?.activity.liveTodos
        // A fourth item can change without changing the three-line preview. Reading rowsInput for
        // the helper shelf must not consume a pending update to the sheet or the transcript.
        if todos != lastReportedTodos {
            lastReportedTodos = todos
            refreshStepsSheet()
            let messages = chat.session.messages
            if let index = ActivityRows.latestReplyIndex(messages) { chat.activityRebuild(messageIds: [messages[index].id]) }
        }
        // The delegate cards follow their children (the ticker, statuses, timers). [perf] Only when what the cards read
        // changed: a todo tick, a goal or a tail read leaves them as they were.
        if cardsNeedRebuild(subagents: provider?.activity.subagents ?? [], turnAnchor: provider?.hiddenTurnAnchor) {
            let ids = Self.helperRebuildMessageIDs(input: chat.input(), previous: previous)
            if !ids.isEmpty { chat.activityRebuild(messageIds: ids) }
        }
        // Display flags may have changed (reasoning on/off, tool progress).
        if let flags = provider?.displayFlags, flags != lastFlags {
            lastFlags = flags
            refreshStepsSheet()
            invalidateCards()
            chat.activityRebuildAll()
        }
    }
    private var lastFlags = DisplayFlags()

    /// What a delegate card reads from the activity (`ActivityRows` cardRow): when it hasn't changed, the cards haven't.
    /// A card that comes to read more (tails, timers) must add it here.
    struct CardKey: Equatable {
        var subagents: [SubagentProgress]
        var turnAnchor: String?
    }

    /// A helper tick changes its request's one anchor. Earlier batches in that request share the same rebuild.
    static func helperRebuildMessageIDs(input: ChatRowBuilder.Input, previous: CardKey?) -> [String] {
        let current = Dictionary(input.activity.subagents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let before = Dictionary((previous?.subagents ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let changed = Set(current.keys).union(before.keys).filter { current[$0] != before[$0] }
        let plan = input.streamingHelpers ?? HelperStatusRows.Plan(input)
        var oldInput = input
        oldInput.activity.subagents = previous?.subagents ?? []
        oldInput.activity.turnAnchor = previous?.turnAnchor
        let oldPlan = HelperStatusRows.Plan(oldInput)
        var ids: Set<String> = []
        for group in plan.groups + oldPlan.groups where group.helpers.contains(where: { changed.contains($0.id) }) {
            ids.insert(input.messages[group.anchor].id)
        }
        let anchorChanged = previous.map { $0.turnAnchor != input.activity.turnAnchor } ?? true
        if anchorChanged, let request = input.messages.last(where: { $0.role == .user })?.id,
           let group = plan.group(requestID: request) {
            ids.insert(input.messages[group.anchor].id)
        }
        let consolidated = Set(plan.groups.flatMap { $0.members.filter { !$0.steps.isEmpty }.map(\.messageId) })
        for message in input.messages where !consolidated.contains(message.id) {
            guard message.parts.contains(where: { if case .tool(let call) = $0 { return call.name == "delegate_task" }; return false }),
                  ActivityRows.inLatestTurn(message, input: input) || ActivityRows.inLatestTurn(message, input: oldInput) else { continue }
            ids.insert(message.id)
        }
        return input.messages.compactMap { ids.contains($0.id) ? $0.id : nil }
    }
    /// The key the delegate cards were last rebuilt for (nil: rebuild on the next delivery).
    private var lastCardKey: CardKey?

    /// Whether the delegate cards read something new since their last rebuild (and notes it as rebuilt).
    func cardsNeedRebuild(subagents: [SubagentProgress], turnAnchor: String?) -> Bool {
        let key = CardKey(subagents: subagents, turnAnchor: turnAnchor)
        guard key != lastCardKey else { return false }
        lastCardKey = key
        return true
    }

    /// Everything was rebuilt some other way: the next delivery rebuilds the cards whatever it carries.
    func invalidateCards() { lastCardKey = nil }

    /// A Tool Calls setting changed (the settings screen plays its own selection tap, once).
    private func settingsChanged() {
        guard let chat else { return }
        invalidateCards()
        chat.activityRebuildAll()
        chat.refreshStatusPresentation()
        // The phase may be unchanged while the Show Steps action moves in or out.
        chat.viewIfLoaded?.setNeedsLayout()
        updateStatusTap()
    }

    // MARK: Rows input (§9, §10)

    func rowsInput() -> ActivityRowsInput {
        var a = ActivityRowsInput()
        a.compactWorkVisible = compactWorkVisible
        a.style = ToolCallSettings.presentationStyle
        a.hideSteps = ToolCallSettings.hidesSteps
        a.fileChanges = ToolCallSettings.fileChanges
        a.revealed = revealed
        guard let chat else { return a }
        a.profile = chat.session.profile
        if let p = provider {
            a.showReasoning = p.displayFlags.showReasoning
            a.toolProgressOff = p.displayFlags.toolProgressOff
            if a.style == .line {
                a.turnPlan = planSummary(p.activity.liveTodos)
                a.planFocus = checklistFocus
                if let items = checklist, TodoRules.active(items) {
                    a.planItems = items
                    if a.turnPlan == nil { a.turnPlan = String(localized: "Plan for this turn") }
                }
            }
            rememberHelpers(p.activity)
            a.subagents = p.activity.subagents
            a.retainedSubagents = retainedHelpers.values.sorted {
                $0.startedAt == $1.startedAt ? $0.id < $1.id : $0.startedAt < $1.startedAt
            }
            a.providerWait = p.providerWait
            if let live = chat.session as? LiveChatSession {
                a.transcriptMeta = live.metaById
                // A standalone todo.updated can precede the first assistant part.
                // Its checklist already shows progress. Keep real retry, queue,
                // connectivity and compaction events, suppress only the local timer.
                if !a.planItems.isEmpty, live.turn.providerWait == nil, let caption = a.providerWait,
                   caption == ProviderWait.waiting(model: live.modelState.model)
                    || caption == ProviderWait.starting(model: live.modelState.model) {
                    a.providerWait = nil
                }
                a.initialDots = live.activityLink.showsInitialDots
                a.interimPending = live.turn.interimBoundaryPending && live.turn.openPart == nil
                a.compacting = live.turn.compacting
                a.generatingTool = live.turn.generatingTool
            }
            var seconds: [String: [Int: Double]] = [:]
            for m in chat.session.messages.suffix(40) where m.role == .assistant {
                let s = p.reasoningSeconds(messageId: m.id)
                if !s.isEmpty { seconds[m.id] = s }
            }
            a.reasoningSeconds = seconds
            a.turnAnchor = p.hiddenTurnAnchor
        }
        a.failedImages = failedImages
        a.taskStates = TodoTaskStates.snapshot()   // [chat-mark-done]
        if a.hideSteps || a.style == .line { noteFolds(a) }
        a.folding = folding
        a.holdingActions = holdingActions
        return a
    }

    /// A reply that turned from working to done while on screen folds its steps (§10.5).
    private func noteFolds(_ input: ActivityRowsInput) {
        guard let chat else { return }
        let messages = chat.session.messages
        let running = chat.session.isRunning
        let anchor = provider?.hiddenTurnAnchor
        for index in max(0, messages.count - 6)..<messages.count where messages[index].role == .assistant {
            let m = messages[index]
            guard m.parts.contains(where: { if case .text = $0 { return false } else { return true } }) else { continue }
            if StepRules.isWorking(m, at: index, in: messages, running: running, turnAnchor: anchor) { workingSeen.insert(m.id); continue }
            guard workingSeen.remove(m.id) != nil else { continue }
            if input.style == .line {
                // A pause isn't completion. Retained Mac rows keep the summary, not the live disclosure.
                if index == messages.count - 1 && chat.hasPromptDock { continue }
                if ActivityRows.retainsWorkLine(m) {
                    if DeviceWord.isMac { chat.collapseLiveWorkLine(m.id) }
                    continue
                }
                chat.collapseLiveWorkLine(m.id)
            }
            guard input.hideSteps, !revealed.contains(m.id), !folding.contains(m.id),
                  StepRules.state(m.parts, working: false) == .done else { continue }
            folding.insert(m.id)
            holdingActions.insert(m.id)
            let id = m.id
            DispatchQueue.main.async { [weak self] in self?.fade(id) }
        }
    }

    // MARK: The fold: fade in place, one removal, slide what moved

    private func stepCells(of messageId: String) -> [ChatBaseCell] {
        guard let chat else { return [] }
        return chat.tableView.visibleCells.compactMap { $0 as? ChatBaseCell }.filter { cell in
            guard cell.rowId.hasPrefix(messageId + "|"), let row = chat.activityRow(id: cell.rowId) else { return false }
            return row.isStepBlock
        }
    }

    private func fade(_ messageId: String) {
        guard let chat else { return }
        let cells = stepCells(of: messageId)
        guard !cells.isEmpty, chat.view.window != nil, !InkBotMotion.reduced else { finishFold(messageId, slide: false); return }
        #if DEBUG
        motionProbe?.foldStarted(messageId: messageId)
        #endif
        faded += cells.map { (view: $0.contentView, cell: $0, rowId: $0.rowId) }
        let curve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.4, y: 0), controlPoint2: CGPoint(x: 1, y: 1))
        let animator = UIViewPropertyAnimator(duration: InkBotMotion.fade, timingParameters: curve)
        animator.addAnimations {
            for v in cells.map(\.contentView) {
                v.alpha = 0
                // Scale toward the top-leading corner (the content view is flipped inside the inverted table).
                let w = v.bounds.width, h = v.bounds.height
                v.transform = CGAffineTransform(scaleX: 1, y: -1)
                    .translatedBy(x: -w * 0.015, y: h * 0.015)
                    .scaledBy(x: 0.97, y: 0.97)
            }
        }
        animator.addCompletion { [weak self] _ in self?.finishFold(messageId, slide: true) }
        animator.startAnimation()
    }

    /// Step 2: one update removes the faded steps (and brings the held action row). A stream glide or the send lift
    /// still moving the rows ends first — the slide never runs on top of them (`steps-fold.ts:69-71`).
    private func finishFold(_ messageId: String, slide: Bool, waited: Int = 0) {
        guard let chat else { return }
        if slide, chat.activityMotionBusy, waited < 36 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                self?.finishFold(messageId, slide: slide, waited: waited + 1)
            }
            return
        }
        #if DEBUG
        motionProbe?.note("finishFold \(messageId) slide=\(slide) busy=\(chat.activityMotionBusy) waited=\(waited)")
        #endif
        folding.remove(messageId)
        holdingActions.remove(messageId)
        foldPending = messageId
        slideWanted = slide && !InkBotMotion.reduced && !chat.activityMotionBusy
        chat.activityRebuild(messageIds: [messageId])
        if !chat.activityHasStepRows(of: messageId) {
            // Landed in that apply (or nothing was left to remove).
            if foldPending == messageId { landFold() }
        } else {
            // The removal waits for a measure in flight; never leave the steps faded if it doesn't come.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.foldPending == messageId else { return }
                self.landFold()
            }
        }
    }

    private func landFold() {
        foldPending = nil
        slideWanted = false
        flipFrames = nil
        for entry in faded { restore(entry.view) }
        faded = []
    }

    private func restore(_ view: UIView) {
        view.layer.removeAllAnimations()
        view.alpha = 1
        view.transform = CGAffineTransform(scaleX: 1, y: -1)
    }

    /// Before an apply while a fold or a reveal waits: where the rows on screen are (for the slide).
    func willApply() {
        guard slideWanted, foldPending != nil || revealPending != nil, let chat else { return }
        var frames: [String: CGFloat] = [:]
        for case let cell as ChatBaseCell in chat.tableView.visibleCells {
            frames[cell.rowId] = cell.convert(cell.bounds, to: chat.view).minY
        }
        flipFrames = frames
    }

    /// After an apply. Faded cells that now show another row come back at once; the fold's own apply (its steps gone)
    /// brings the faded views back and slides every row that moved from where it was (380 ms); a reveal fades its steps
    /// in (200 ms). Returns whether rows slide (the chat then starts no stream glide of its own).
    @discardableResult
    func didApply() -> Bool {
        faded.removeAll { entry in
            guard entry.cell.rowId != entry.rowId || entry.cell.window == nil else { return false }
            restore(entry.view)
            return true
        }
        guard let chat else { return false }
        var slid = false
        if let id = foldPending, !chat.activityHasStepRows(of: id) {
            let frames = flipFrames
            landFold()
            if let frames { slid = slide(from: frames, fold: true) }
            #if DEBUG
            if !slid { motionProbe?.foldEnded() }
            #endif
        }
        if let id = revealPending, chat.activityHasStepRows(of: id) {
            revealPending = nil
            if let frames = flipFrames, slideWanted { slid = slide(from: frames) || slid }
            flipFrames = nil
            slideWanted = false
            if !InkBotMotion.reduced {
                for cell in stepCells(of: id) {
                    cell.contentView.alpha = 0
                    UIView.animate(withDuration: InkBotMotion.fade, delay: 0, options: [.allowUserInteraction]) { cell.contentView.alpha = 1 }
                }
            }
        }
        viewportChanged()
        return slid
    }

    /// Step 3: every visible row that moved starts where it was (a transform equal to old − new) and slides home. Rows
    /// that arrived at the newest end (the reply's action row) travel with the row above them.
    private func slide(from frames: [String: CGFloat], fold: Bool = false) -> Bool {
        guard let chat else { return false }
        let table = chat.tableView
        table.layoutIfNeeded()
        let ordered = (table.indexPathsForVisibleRows ?? []).sorted { $0.row < $1.row }
            .compactMap { table.cellForRow(at: $0) as? ChatBaseCell }
        var deltas: [CGFloat?] = ordered.map { cell in frames[cell.rowId].map { $0 - cell.convert(cell.bounds, to: chat.view).minY } }
        if let known = deltas.firstIndex(where: { $0 != nil }) {
            for i in 0..<known { deltas[i] = deltas[known] }
        }
        var moved: [UITableViewCell] = []
        for (cell, delta) in zip(ordered, deltas) {
            guard let delta, abs(delta) > 0.5 else { continue }
            // The table is flipped: a screen offset of +d is −d in its coordinates.
            cell.transform = CGAffineTransform(translationX: 0, y: -delta)
            moved.append(cell)
        }
        #if DEBUG
        motionProbe?.note("slide \(moved.count) rows: \(zip(ordered, deltas).compactMap { c, d in d.map { "\(c.rowId):\(Int($0))" } })")
        #endif
        guard !moved.isEmpty else { return false }
        let curve = UICubicTimingParameters(controlPoint1: CGPoint(x: 0.3, y: 0.1), controlPoint2: CGPoint(x: 0.2, y: 1))
        let animator = UIViewPropertyAnimator(duration: 0.38, timingParameters: curve)   // motion-ok: see the check of `moved` and its callers
        animator.addAnimations { moved.forEach { $0.transform = .identity } }
        #if DEBUG
        if fold { animator.addCompletion { [weak self] _ in self?.motionProbe?.foldEnded() } }
        #endif
        animator.startAnimation()
        return true
    }

    // MARK: Show Steps / Hide Steps (§10.5)

    /// The reply menu's item for `messageId` (nil when it has no steps to show or hide). The menus stream appends it last
    /// (`StepsMenu.item(forMessage:in:)`).
    func stepsMenuItem(forMessage messageId: String) -> UIAction? {
        guard let chat else { return nil }
        let messages = chat.session.messages
        guard let index = messages.lastIndex(where: { $0.id == messageId }), messages[index].role == .assistant else { return nil }
        let m = messages[index]
        let style = ToolCallSettings.presentationStyle
        if style == .header || style == .line {
            // The request can span multiple assistant IDs, including a text-only final answer.
            guard m.sender == nil, m.job == nil else { return nil }
            guard !turnHistory(endingAt: messageId).isEmpty else { return nil }
            let title = style == .line ? String(localized: "Work process") : String(localized: "Show Steps")
            let action = UIAction(title: title, image: UIImage(systemName: "list.bullet")) { [weak self] _ in
                self?.openStepsSheet(forMessage: messageId)
            }
            action.accessibilityIdentifier = "message.work-process"
            return action
        }
        guard ToolCallSettings.hidesSteps else { return nil }
        let flags = provider?.displayFlags ?? DisplayFlags()
        guard Self.history(in: messages[index...index], flags: flags).isEmpty == false else { return nil }
        if revealed.contains(messageId) {
            return UIAction(title: String(localized: "Hide Steps"), image: UIImage(systemName: "list.bullet")) { [weak self] _ in self?.hideSteps(messageId) }
        }
        let working = StepRules.isWorking(m, at: index, in: messages, running: chat.session.isRunning, turnAnchor: provider?.hiddenTurnAnchor)
        guard StepRules.state(m.parts, working: working) == .done else { return nil }
        return UIAction(title: String(localized: "Show Steps"), image: UIImage(systemName: "list.bullet")) { [weak self] _ in self?.showSteps(messageId) }
    }

    private func showSteps(_ id: String) {
        guard let chat else { return }
        revealed.insert(id)
        revealPending = id
        // The rows above make room by sliding, like the fold (the reply keeps its place).
        slideWanted = !InkBotMotion.reduced && !chat.activityMotionBusy
        chat.activityRebuild(messageIds: [id])
        if revealPending == id && chat.activityHasStepRows(of: id) { revealPending = nil; slideWanted = false; flipFrames = nil }
    }

    private func hideSteps(_ id: String) {
        revealed.remove(id)
        folding.insert(id)
        fade(id)
    }

    // MARK: In Header (§10.4)

    private func updateStatusTap() {
        let on = !identityShowsWork && ToolCallSettings.presentationStyle == .header && (provider?.statusIsWorking ?? false)
        statusTap.isHidden = !on
        statusTap.accessibilityLabel = String(localized: "\(chat?.session.statusText ?? String(localized: "Working")). Show Steps")
    }

    @objc private func statusTapped() {
        Haptics.play(.selection)
        openStepsSheet(forMessage: nil)
    }

    struct TurnHistory {
        var steps: [StepsListViewController.Step] = []
        var updates: [String] = []
        var thought: String?
        var request: String?
        var plan: String?
        var planItems: [TodoItem] = []
        var running = false
        var isEmpty: Bool { steps.isEmpty && updates.isEmpty && thought == nil && plan == nil && planItems.isEmpty }
        var summary: String? {
            guard !updates.isEmpty else { return thought }
            return (updates + [thought].compactMap { $0 }).joined(separator: "\n\n")
        }
    }

    /// Read only the range bounded by this request. A new prompt must never inherit the previous reply’s records.
    static func history(in messages: ArraySlice<ChatMessage>, flags: DisplayFlags,
                        input: ChatRowBuilder.Input? = nil) -> TurnHistory {
        var record = TurnHistory()
        var thoughts: [String] = []
        // Include reports with their owning batch without copying unrelated background notices.
        var reports: [Int: [String]] = [:]
        if let input, input.activity.style == .line, messages.contains(where: { m in
            m.parts.contains { if case .tool(let call) = $0 { return call.name == "delegate_task" }; return false }
        }) {
            let plan = input.streamingHelpers ?? HelperStatusRows.Plan(input)
            for group in plan.groups where messages.indices.contains(group.anchor) {
                reports[group.anchor] = group.members.compactMap { $0.result?.result }
            }
        }
        for index in messages.indices where messages[index].role == .assistant {
            let message = messages[index]
            // Include public updates in the detail sheet without removing their chat bubbles.
            let notes = input.map { ProgressNotes.folded(message, at: index, input: $0) } ?? []
            for (partIndex, part) in message.parts.enumerated() {
                switch part {
                case .text(let text) where notes.contains(partIndex):
                    let visible = ChatText.trimmed(ReasoningTags.strip(text, streaming: message.isStreaming))
                    guard !visible.isEmpty else { continue }
                    if input?.activity.style == .line { record.updates.append(visible) }
                    else { thoughts.append(visible) }
                case .reasoning(let text) where flags.showReasoning:
                    let visible = ChatText.trimmed(ReasoningTags.strip(text, streaming: message.isStreaming))
                    if !visible.isEmpty { thoughts.append(visible) }
                case .tool(let call):
                    if call.state != .failed {
                        if ChatRunSummary.isSilent(call.name) { continue }
                        if flags.toolProgressOff && !ChatRunSummary.isFileEdit(call.name) && !ToolCards.isCardTool(call.name) { continue }
                    }
                    record.steps.append(.init(messageId: message.id, call: call))
                default: continue
                }
            }
            if let batch = reports[index] { record.updates += batch }
        }
        if !thoughts.isEmpty { record.thought = thoughts.joined(separator: "\n\n") }
        return record
    }

    func turnHistory(endingAt messageId: String?) -> TurnHistory {
        guard let session = chat?.session else { return TurnHistory() }
        let messages = session.messages
        let anchor = provider?.hiddenTurnAnchor
        let live = session as? LiveChatSession
        let corrections = live?.turn.correctionIds
        func startsTurn(_ message: ChatMessage) -> Bool {
            (message.role == .user && corrections?.contains(message.id) != true)
                || (message.role == .system && message.job != nil)
        }
        var end = messages.count - 1
        if let messageId {
            guard let match = messages.lastIndex(where: { $0.id == messageId }) else { return TurnHistory() }
            end = match
            while end + 1 < messages.count, messages[end].id != anchor, !startsTurn(messages[end + 1]) { end += 1 }
        }
        var start = end
        while start >= 0, !startsTurn(messages[start]) {
            // A hidden turn starts immediately AFTER its anchor. Opening that reply still shows its own turn.
            if messages[start].id == anchor, start < end || messageId == nil { break }
            start -= 1
        }
        let latest = end == messages.count - 1 && (messageId == nil || messageId != anchor)
        let running = latest && (session.isRunning || (session as? ChatExternalWork)?.externalWorking == true)
        // Read the same public updates and owned reports as the transcript.
        var input = ChatRowBuilder.Input(messages: messages, isRunning: running, botName: "", expanded: [])
        input.activity.style = ToolCallSettings.presentationStyle
        input.activity.turnAnchor = anchor
        input.activity.transcriptMeta = live?.metaById ?? [:]
        input.activity.subagents = provider?.activity.subagents ?? []
        input.activity.retainedSubagents = Array(retainedHelpers.values)
        input.activity.interimPending = running && live?.turn.interimBoundaryPending == true && live?.turn.openPart == nil
        let replies = messages[(start + 1)..<(end + 1)]
        var record = Self.history(in: replies, flags: provider?.displayFlags ?? DisplayFlags(), input: input)
        record.request = start >= 0 ? messages[start].id : messages.first?.id
        record.running = running
        if running {
            // A task list is independent of the tool display flag and can precede the first assistant message.
            let todos = provider?.activity.liveTodos
            record.plan = planSummary(todos)
            if record.plan != nil { record.planItems = todos ?? [] }
        }
        return record
    }

    func turnHistoryAction() -> UIAction? {
        guard !turnHistory(endingAt: nil).isEmpty else { return nil }
        let item = UIAction(title: String(localized: "Work process"), image: UIImage(systemName: "list.bullet")) { [weak self] _ in
            self?.openStepsSheet(forMessage: nil)
        }
        item.accessibilityIdentifier = "chat.more.turn-history"
        return item
    }

    func openStepsSheet(forMessage messageId: String?, from presenter: UIViewController? = nil) {
        guard let chat else { return }
        let host = presenter ?? chat
        guard host.presentedViewController == nil, !host.isBeingDismissed else { return }
        let target = messageId == "waiting" ? nil : messageId
        let record = turnHistory(endingAt: target)
        #if targetEnvironment(macCatalyst)
        // [mac-layout] The live turn's steps open in the inspector beside the chat when the window has one.
        if messageId == nil, record.summary == nil, let inspector = MacInspector.beside(chat) { inspector.show(.steps); return }
        #endif
        let list = StepsListViewController(steps: record.steps, live: record.running,
                                           showsPlan: openedPlanRequest != nil && openedPlanRequest == record.request)
        list.onPlanDisclosure = { [weak self, request = record.request] expanded in
            self?.openedPlanRequest = expanded ? request : nil
        }
        list.apply(record)
        list.openStep = { [weak self] step in
            guard let self else { return UIViewController() }
            return self.stepDetail(messageId: step.messageId, call: step.call)
        }
        stepsSheet = list
        // Assistant IDs may be reconciled when the final history arrives. Bind to the originating prompt.
        stepsSheetMessage = .some(record.running ? nil : target)
        stepsSheetRequest = record.request
        let navigation = ChatSheet.wrap(list, title: String(localized: "Work process"), detents: [.medium(), .large()])
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        host.present(navigation, animated: !InkBotMotion.reduced)
    }

    /// [mac-layout] The inspector's Steps: the latest turn's, kept live as the sheet is.
    func makeStepsList() -> StepsListViewController {
        let list = StepsListViewController(steps: turnHistory(endingAt: nil).steps, live: true)
        list.openStep = { [weak self] step in
            guard let self else { return UIViewController() }
            return self.stepDetail(messageId: step.messageId, call: step.call)
        }
        stepsSheet = list
        stepsSheetMessage = .some(nil)
        return list
    }

    private func refreshStepsSheet() {
        guard let sheet = stepsSheet, case .some(let message) = stepsSheetMessage else { return }
        var record = turnHistory(endingAt: message)
        if sheet.compact {
            sheet.update(record.steps)
            return
        }
        // Only the inspector follows a new prompt. A reader in a sheet stays in the turn they opened.
        if let request = stepsSheetRequest, record.request != request {
            // A queued send can start in the same frame that finishes the previous turn.
            record = turnHistory(endingAt: request)
            guard record.request == request else { sheet.finishFollowing(); return }
            stepsSheetMessage = .some(request)
        }
        stepsSheetRequest = record.request
        sheet.apply(record)
    }

    // MARK: Generated images (§11.3)

    /// A good path that wouldn't load turns its row into the link row (one size change); the link's tap tries again.
    func imageFailed(path: String, messageId: String, retry: Bool) {
        if retry { guard failedImages.remove(path) != nil else { return } } else { guard failedImages.insert(path).inserted else { return } }
        chat?.activityRebuild(messageIds: [messageId])
    }

    // MARK: The step sheet (§12)

    func stepDetail(messageId: String, call: ToolCall) -> StepDetailViewController {
        let details = chat?.session as? ChatToolDetails
        let detail = details?.toolDetail(messageId: messageId, toolId: call.id)
        var source: StepOutputSource?
        if let ref = detail?.payloadRef, let live = chat?.session as? LiveChatSession {
            source = StepOutputSource(client: live.client, routeName: live.perfFeatures?.routeName ?? "inkbot-bridge-performance", ref: ref)
        }
        let page = StepDetailViewController(call: call, detail: detail, source: source)
        let toolId = call.id
        page.callProvider = { [weak chat] in
            guard let message = chat?.session.messages.last(where: { $0.id == messageId }) else { return nil }
            for case .tool(let current) in message.parts where current.id == toolId { return current }
            return nil
        }
        page.detailProvider = { [weak details] in details?.toolDetail(messageId: messageId, toolId: toolId) }
        if detail?.screenshot != nil, let live = chat?.session as? LiveChatSession {      // [screen] the step's screenshot
            let made = detail?.screenshot?.capturedAt ?? live.messages.first { $0.id == messageId }?.timestamp?.timeIntervalSince1970
            page.screenshotContext = .init(client: live.client, profile: live.profile, sessionId: live.readSessionId, completedAt: made)
        }
        openStepDetail = page
        return page
    }

    #if targetEnvironment(macCatalyst)
    /// Select the native popover before any access to sheetPresentationController. Pushed
    /// reports and operations stay inside the same presentation, never over the inspector.
    static func detailPopover(_ page: UIViewController, title: String, from host: UIViewController,
                              anchor: UIView?) -> UINavigationController {
        page.title = title
        page.navigationItem.largeTitleDisplayMode = .never
        let panel = UINavigationController(rootViewController: page)
        panel.modalPresentationStyle = .popover
        panel.preferredContentSize = CGSize(width: dp(520), height: dp(480))
        SheetStyle.anchorPopover(panel, item: nil, sourceView: anchor, in: host)
        if let popover = panel.popoverPresentationController {
            popover.passthroughViews = []
            // The originating cell can be reused during streaming. Pin its visible rect to the chat.
            if let source = popover.sourceView, source !== host.view {
                let rect = source.convert(source.bounds, to: host.view).intersection(host.view.bounds)
                popover.sourceView = host.view
                popover.sourceRect = rect.isEmpty ? CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1) : rect
            }
        }
        return panel
    }
    #endif

    private func presentActivityDetail(_ page: UIViewController, title: String, in chat: ChatViewController,
                                       matching matches: (ChatRow) -> Bool) {
        #if targetEnvironment(macCatalyst)
        let path = chat.tableView.indexPathsForVisibleRows?.first { path in
            chat.rows.indices.contains(path.row) && matches(chat.rows[path.row])
        }
        let anchor = path.flatMap { chat.tableView.cellForRow(at: $0) }
        let panel = Self.detailPopover(page, title: title, from: chat, anchor: anchor)
        #else
        let panel = ChatSheet.wrap(page, title: title)
        #endif
        chat.present(panel, animated: !InkBotMotion.reduced)
    }

    /// A step row or a bubble line; pushed inspector pages do not use this presentation.
    func presentStep(messageId: String, call: ToolCall) {
        guard let chat, chat.presentedViewController == nil else { return }
        let page = stepDetail(messageId: messageId, call: call)
        presentActivityDetail(page, title: StepDetailViewController.title(call), in: chat) { $0.messageId == messageId }
    }

    // MARK: The shelf (§4–§7)

    private func pieceView(_ kind: ShelfPieceKind) -> ShelfPieceView {
        shelf.piece(kind) {
            let body: UIView
            switch kind {
            case .goal: body = goalBody
            case .tasks: body = tasksBody
            case .subagents: body = subagentsBody
            case .previousTasks: body = previousBody
            case .background: body = backgroundBody     // [background]
            case .teammates: body = teammatesBody       // [v0.23.3]
            case .browser: body = UIView()          // [browser] a chip only: it opens the viewer
            case .phone: body = UIView()            // [phone-calls] a chip only: it opens the call sheet
            }
            let piece = ShelfPieceView(kind: kind, body: body)
            piece.onToggle = { [weak self] in self?.toggle(kind) }
            (body as? TasksBody)?.onResize = { [weak self] in self?.updateShelf(animated: false) }
            piece.header.accessibilityIdentifier = "chat.shelf.\(kind)"
            if kind == .goal {
                piece.header.showsMore = true
                piece.header.showsLeadingDot = true
                piece.addInteraction(UIContextMenuInteraction(delegate: self))
            }
            if kind == .previousTasks { piece.header.more.accessibilityLabel = String(localized: "Previous Tasks Actions") }
            if kind == .subagents { wireSubagents() }
            if kind == .goal { wireGoal() }
            return piece
        }
    }

    /// [Mac AAA 2026-11-16] The helpers row's count: a queued helper was counted as running ("3 running" over a list
    /// with one Queued, beside the inspector's "2 working"). "2 running · 1 queued · 1 done".
    static func helperCounts(live: [SubagentStatus], done: Int) -> String {
        let queued = live.filter { $0 == .queued }.count
        let running = live.count - queued
        return [running > 0 ? String(localized: "\(running) running") : nil, queued > 0 ? String(localized: "\(queued) queued") : nil, done > 0 ? String(localized: "\(done) done") : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// [phone-calls] The folded pill is the call's own button: the call is its only current word, or the only thing
    /// that needs you.
    private var opensCallDirectly: Bool {
        phoneChip != nil && (shelf.summary.current.map(\.kind) == [.phone] || shelf.summary.singleAttentionKind == .phone)
    }

    private func toggle(_ kind: ShelfPieceKind) {
        if shelf.directDetailKind == kind, openPieces.contains(kind) {
            shelf.onCollapseAll?()
            return
        }
        if kind == .browser { onBrowserChip?(); return }    // [browser]
        if kind == .phone { onPhoneChip?(); return }        // [phone-calls]
        acknowledgeOpenHelperFailure()
        subagentsBody.endEditing(true)
        openPieces = openPieces.contains(kind) ? [] : [kind]
        updateShelf(animated: true)
    }

    private func hideKey(_ goal: GoalSnapshot) -> String {
        "\(chat?.session.profile ?? "")|goal|\(goal.title)|\(goal.createdAt ?? 0)"
    }

    private func hideKey(_ todos: [TodoItem]) -> String {
        "\(chat?.session.profile ?? "")|tasks|" + todos.map { "\($0.id):\($0.status.rawValue):\($0.content)" }.joined(separator: "\n")
    }

    /// Hide: a done goal or a finished Previous tasks list leaves the shelf for good (this run of the app).
    private func hide(_ key: String, _ kind: ShelfPieceKind) {
        Haptics.play(.selection)
        Self.hiddenPieces.insert(key)
        openPieces.remove(kind)
        updateShelf(animated: true)
    }

    /// The chat's Escape ladder calls this after presented UI, before the inspector or Stop.
    var hasExpandedActivityShelf: Bool {
        DeviceWord.isMac && shelf.canDismiss && chat?.presentedViewController == nil
    }

    @discardableResult
    func dismissActivityShelfIfNeeded() -> Bool {
        guard hasExpandedActivityShelf else { return false }
        // A composition owns Escape; do not fall through to Stop or discard marked text.
        if !subagentsBody.hasMarkedSteerText, chat?.composer.textView.markedTextRange == nil {
            dismissView.dismiss()
        }
        return true
    }

    private func foldShelf() {
        subagentsBody.endEditing(true)
        openPieces.removeAll()
        selectedSubagent = nil
        selectedBackground = nil
        shelf.expanded = false
        if DeviceWord.isMac { dismissView.sync() }
    }

    private func workPhase(_ chat: ChatViewController, _ provider: ChatActivityProviding) -> WorkPhase {
        let prompts = (chat.session as? ChatPrompting)?.prompts
        let external = (chat.session as? ChatExternalWork)?.externalWorking == true
        let paused = chat.session.connection != .ready || prompts?.needsInput != nil || prompts?.clarifyUndelivered == true
        return WorkPhase(running: (chat.session.isRunning && provider.statusIsWorking) || external || provider.activity.hasLiveSubagents,
                         paused: paused, turnAnchor: provider.hiddenTurnAnchor)
    }

    private func resetPlanAcknowledgement() {
        activePlanIDs = []
        completionDismissal?.cancel()
        completionDismissal = nil
    }

    /// The store retains finished lists for reconciliation. Acknowledge only an observed
    /// live → complete transition, once, never a snapshot read on opening the chat.
    private func acknowledgingPlan(_ items: [TodoItem]?, phase: WorkPhase) -> Bool {
        if phase.turnAnchor != lastWorkPhase?.turnAnchor { resetPlanAcknowledgement() }
        guard attached, phase.running, !phase.paused, let items, !items.isEmpty else {
            resetPlanAcknowledgement()
            return false
        }
        if TodoRules.active(items) {
            resetPlanAcknowledgement()
            activePlanIDs = items.map(\.id)
            return false
        }
        guard items.allSatisfy({ $0.status == .completed }), activePlanIDs == items.map(\.id) else {
            resetPlanAcknowledgement()
            return false
        }
        if completionDismissal == nil {
            completionDismissal = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(1230)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.resetPlanAcknowledgement()
                self.updateShelf(animated: true)
            }
        }
        return true
    }

    func updateShelf(animated: Bool) {
        guard installed, let chat, let p = provider else { return }
        let a = p.activity
        chat.updateIdentityHelpers(running: a.hasLiveSubagents || !backgroundTasks.isEmpty)
        // A reply can finish before its helpers or commands. Count them even when the transcript already
        // shows them inline and they won't get a separate shelf entry.
        if let face = chat.titleAccessoryView as? HeadView, face.moodProfile == chat.session.profile {
            face.chatHasLiveWork = chat.session.isRunning || (chat.session as? ChatExternalWork)?.externalWorking == true
                || a.hasLiveSubagents || !backgroundTasks.isEmpty
        }
        rememberHelpers(a)
        let hasHelpers = !a.subagents.isEmpty || !a.liveSubagents.isEmpty || !a.unreadHelperFailures.isEmpty || !unreadHelperFailures.isEmpty
        var coveredHelpers: Set<String> = []
        if hasHelpers {
            let input = chat.input()
            let plan = input.streamingHelpers ?? HelperStatusRows.Plan(input)
            trackedHelperAnchorRowIDs = plan.latestHelperAnchorRowIDs(messages: input.messages)
            let visible: Set<String>?
            if chat.view.window != nil {
                let ids = Set(chat.tableView.visibleCells.compactMap { ($0 as? ChatBaseCell)?.rowId })
                visible = ids.isEmpty ? nil : ids
            } else {
                visible = nil
            }
            lastVisibleHelperAnchors = visible.map { trackedHelperAnchorRowIDs.intersection($0) } ?? trackedHelperAnchorRowIDs
            coveredHelpers = plan.shelfCoveredIDs(visibleRowIDs: visible, messages: input.messages)
            // Inline tool coverage may hide old results, never an active robot.
            coveredHelpers.subtract(a.liveSubagents.map(\.id))
            if let page = progressPage { coveredHelpers.subtract(page.seen) }
        } else {
            trackedHelperAnchorRowIDs = []
            lastVisibleHelperAnchors = []
        }
        let now = Date().timeIntervalSince1970
        let idle = !chat.session.isRunning
        var goal = a.control.capability == .unsupported ? nil : a.goal
        if let g = goal, g.status == .done, Self.hiddenPieces.contains(hideKey(g)) { goal = nil }
        let live = a.liveSubagents
        // The card lists this turn's helpers, finished ones too (with their results), while any runs; once all are done
        // it stays while you have one open, until you fold it or the next message clears them. A finished child only
        // keeps its Steer row while words you typed to it are still in the field.
        if p.activityStore != nil {
            unreadHelperFailures = Dictionary(a.unreadHelperFailures.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        } else {
            for child in a.unreadHelperFailures where !readHelperFailures.contains(child.id) {
                unreadHelperFailures[child.id] = child
            }
            for child in a.subagents {
                if child.status == .failed && !readHelperFailures.contains(child.id) {
                    unreadHelperFailures[child.id] = child
                } else {
                    unreadHelperFailures.removeValue(forKey: child.id)
                }
            }
        }
        var turn = a.subagents.filter { !coveredHelpers.contains($0.id) && ($0.isLive || !$0.isDelegateStandIn || $0.status == .failed) }
        let rosterIds = Set(turn.map(\.id))
        turn += unreadHelperFailures.values.filter { !rosterIds.contains($0.id) && !coveredHelpers.contains($0.id) }.sorted { $0.id < $1.id }
        let keepOpen = openPieces.contains(.subagents) && selectedSubagent.map { id in turn.contains { $0.id == id } } == true
        let unreadFailures = turn.filter { unreadHelperFailures[$0.id] != nil }
        var shown = !live.isEmpty || keepOpen ? turn : unreadFailures
        var ended: String?
        if let sel = selectedSubagent {
            if let child = turn.first(where: { $0.id == sel }) {
                if child.isLive {
                    announcedEnd = nil
                } else {
                    if openPieces.contains(.subagents), announcedEnd != sel, selectedSnapshot?.isLive == true,
                       !DeviceWord.isMac || child.status != .interrupted {
                        announcedEnd = sel
                        InkBotAnnounce.say(HelperStatusRows.Group.summary([child]))
                    }
                    if !(steerDrafts[sel] ?? "").isEmpty { ended = sel }
                }
                selectedSnapshot = child
            } else if subagentsBody.isEditingSteer, !(steerDrafts[sel] ?? "").isEmpty,
                      var child = selectedSnapshot.flatMap({ $0.id == sel ? $0 : nil }) {
                // Keep the edit target until the field lets go. A roster refresh doesn't confirm success.
                if child.isLive { child.status = .dispatched }
                shown.append(child)
                ended = sel
            }
        }
        let previousShown = idle && live.isEmpty && a.liveTodos == nil && TodoRules.active(a.retainedTodos)
            && !Self.hiddenPieces.contains(hideKey(a.retainedTodos))
        let visibleTeammates = TeammateWaitsStore.shared.visible(teammateWaits, now: now)
        lastVisibleTeammates = visibleTeammates
        let teammateSummary = TeammateWaitsSummary(visibleTeammates)
        var present: Set<ShelfPieceKind> = []
        if goal != nil { present.insert(.goal) }
        let phase = workPhase(chat, p)
        let finishing = acknowledgingPlan(a.liveTodos, phase: phase)
        lastWorkPhase = phase
        if let todos = a.liveTodos, TodoRules.active(todos) || finishing { present.insert(.tasks) }
        if !shown.isEmpty { present.insert(.subagents) }
        if previousShown { present.insert(.previousTasks) }
        inlineJobIDs = visibleJobIDs(in: chat)
        let independent = backgroundTasks.filter { !inlineJobIDs.contains($0.id) }
        let measured = independent.count == 1 ? independent.first?.progressFraction : nil
        let plan = a.liveTodos ?? (previousShown ? a.retainedTodos : [])
        if let page = progressPage {
            let children = turn.filter { $0.isLive || page.seen.contains($0.id) || unreadHelperFailures[$0.id] != nil }
            if let id = page.selected, !children.contains(where: { $0.id == id }) { page.selected = nil }
            let id = page.selected
            let settled = idle && !phase.running && !phase.paused && jobFailures.isEmpty
            page.render(items: plan, retained: settled ? a.retainedTodos : [], previous: previousShown,
                        paused: phase.paused, offline: chat.session.connection != .ready,
                        children: children, colors: shelf.work.colors, jobs: independent.count, jobFraction: measured)
            page.body.update(children: children, selected: id, tail: id.flatMap { a.tails[$0] ?? retainedHelperTails[$0] },
                             draft: id.flatMap { steerDrafts[$0] } ?? "", feedback: id.flatMap { steerFeedback[$0] },
                             busy: id.map { steerBusy.contains($0) } ?? false, wide: false, width: shelfWidth, now: now)
            if let id {
                let enabled = p.activityStore != nil && chat.session.connection == .ready && children.contains { $0.id == id && $0.isLive && !$0.isDelegateStandIn }
                for case let detail as SubagentDetailView in page.body.allSubviews {
                    detail.field.isEnabled = enabled
                    detail.stop.isEnabled = enabled && !steerBusy.contains(id)
                    detail.send.isEnabled = detail.stop.isEnabled && !(detail.field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
            }
        }
        if !jobFailures.isEmpty && !shelf.expanded {
            foldedJob = .failed
        } else if !independent.isEmpty && chat.session.connection != .ready && !shelf.expanded {
            foldedJob = .offline
        } else if let first = independent.first {
            let label = backgroundStopping.contains(first.id) ? String(localized: "Stopping…") : first.activityPurpose
            foldedJob = .running(independent.count, label)
        } else if jobSucceeded && present.isEmpty && visibleTeammates.isEmpty && browserChip == nil && phoneChip == nil && !phase.running {
            foldedJob = .finished
        } else {
            foldedJob = .none
            jobSucceeded = false
        }
        let alerting = foldedJob == .failed || foldedJob == .offline
        shelf.work.update(items: plan, helpers: alerting ? [] : live.map(\.id), tasksRunning: phase.running && !previousShown,
                          paused: phase.paused, completed: finishing, background: foldedJob, jobFraction: measured)
        if foldedJob != .none || (shelf.expanded && !backgroundTasks.isEmpty) { present.insert(.background) }
        if !visibleTeammates.isEmpty { present.insert(.teammates) }   // [v0.23.3]
        if browserChip != nil { present.insert(.browser) }      // [browser]
        if phoneChip != nil { present.insert(.phone) }          // [phone-calls]
        // New categories never open the overview or a detail. Their independent lifetimes are unchanged.
        openPieces.formIntersection(present)
        if present.isEmpty { shelf.expanded = false }

        if let goal {
            let piece = pieceView(.goal)
            // A row: "Goal" on the left, its state and turn on the right ("Active · Turn 3/20").
            let state = ControlRules.chipWords(goal)
            let value = state.hasPrefix("Goal ") ? String(state.dropFirst(5)) : state
            piece.header.set(words: String(localized: "Goal"), value: value.prefix(1).uppercased() + value.dropFirst(), spoken: state, spinner: nil)
            piece.header.leadingDot.backgroundColor = {
                switch ControlRules.tone(goal) {
                case .blocked: return ChatPalette.red
                case .done: return ChatPalette.label2
                case .active: return ChatPalette.green
                case .waiting: return ChatPalette.orange
                }
            }()
            piece.header.more.menu = goalMenu(goal, entry: a.control)
            goalBody.update(goal, entry: a.control)
        }
        if let todos = a.liveTodos, present.contains(.tasks) {
            let piece = pieceView(.tasks)
            let spinning = phase.running && !phase.paused && todos.contains { $0.status == .inProgress }
            let done = todos.filter { $0.status == .completed }.count
            piece.header.set(words: String(localized: "Tasks"), value: ActivityShelfView.taskProgress(done: done, total: todos.count),
                             spoken: DeviceWord.isMac ? nil : TodoRules.chipWords(todos, previous: false),
                             spinner: spinning && done > 0 ? ChatPalette.label2 : nil)
            piece.header.spinner?.mark = .ring(done: done, total: todos.count)
            tasksBody.update(todos, historical: false)
        }
        if !shown.isEmpty {
            let piece = pieceView(.subagents)
            subagentsBody.workColors = shelf.work.colors
            let done = shown.filter { $0.status == .completed }.count
            let summary = HelperStatusRows.Group.summary(shown)
            if live.isEmpty {
                let failed = shown.filter { $0.status == .failed }.count
                piece.header.set(words: shown.count == 1 ? String(localized: "Helper") : String(localized: "Helpers"),
                                 value: failed > 0 ? String(localized: "\(failed) failed") : done == shown.count
                                    ? String(localized: "\(done) finished") : String(localized: "Result unconfirmed"),
                                 spoken: summary, spinner: nil)
            } else {
                piece.header.set(words: live.count == 1 && done == 0 ? String(localized: "Helper") : String(localized: "Helpers"),
                                 value: Self.helperCounts(live: live.map(\.status), done: done),
                                 spoken: summary,
                                 spinner: phase.paused ? nil : ChatPalette.tintText)
                piece.header.spinner?.mark = .robot
            }
            if let sel = selectedSubagent, !shown.contains(where: { $0.id == sel }) { selectedSubagent = nil }
            // Wide (the Mac, iPad): the list and a page side by side, so one is always open (a running one first).
            let wide = openPieces.contains(.subagents) && shelfWidth >= SubagentsBody.wideWidth
            if wide, openPieces.contains(.subagents), selectedSubagent == nil {
                selectedSubagent = (live.first ?? shown.first)?.id
                selectedSnapshot = shown.first { $0.id == selectedSubagent }
            }
            subagentsBody.update(children: shown, selected: openPieces.contains(.subagents) ? selectedSubagent : nil,
                                 tail: selectedSubagent.flatMap { a.tails[$0] },
                                 draft: selectedSubagent.flatMap { steerDrafts[$0] } ?? "",
                                 feedback: ended != nil ? .init(text: String(localized: "This helper finished"), isError: false)
                                     : selectedSubagent.flatMap { steerFeedback[$0] },
                                 busy: ended != nil || (selectedSubagent.map { steerBusy.contains($0) } ?? false),
                                 wide: wide, width: shelfWidth - dp(12), now: now)
        }
        if !backgroundTasks.isEmpty {                           // [background]
            let piece = pieceView(.background)
            piece.header.set(words: String(localized: "Background"), value: String(localized: "\(backgroundTasks.count) running"),
                             spoken: BackgroundProcess.chipWords(backgroundTasks) ?? String(localized: "Background task"), spinner: ChatPalette.label2)
            if let sel = selectedBackground, !backgroundTasks.contains(where: { $0.id == sel }) { selectedBackground = nil }
            let wide = shelfWidth >= BackgroundTasksBody.wideWidth
            if wide, openPieces.contains(.background), selectedBackground == nil {
                selectedBackground = backgroundTasks.first?.id
            }
            backgroundBody.update(backgroundTasks, selected: selectedBackground, stopping: backgroundStopping,
                                  timing: backgroundTiming, wide: wide, width: shelfWidth - dp(12), now: now)
        } else {
            selectedBackground = nil
        }
        if !visibleTeammates.isEmpty {                          // [v0.23.3]
            let piece = pieceView(.teammates)
            piece.header.set(words: String(localized: "Waiting on teammates"), value: teammateSummary.overviewValue,
                             spoken: teammateSummary.accessibilityWords,
                             spinner: teammateSummary.isWorking ? ChatPalette.label2 : nil)
            piece.header.showsMore = true
            piece.header.more.accessibilityLabel = String(localized: "Teammates Actions")
            let currentWaits = visibleTeammates
            piece.header.more.menu = UIMenu(children: [
                UIAction(title: currentWaits.count == 1 ? String(localized: "Dismiss") : String(localized: "Dismiss All"),
                         image: UIImage(systemName: "eye.slash")) { [weak self] _ in
                    Haptics.play(.selection)
                    self?.dismissAllTeammates(currentWaits)
                },
            ])
            let bots = M2Wiring.model?.bots ?? []
            teammatesBody.update(visibleTeammates, displayName: { target in
                bots.first(where: { $0.id == target })?.name
                    ?? bots.first(where: { $0.id.caseInsensitiveCompare(target) == .orderedSame })?.name
                    ?? BotDeliveryRow.fallbackDisplayName(for: target)
            }, now: now)
        }
        if present.contains(.previousTasks) {
            let piece = pieceView(.previousTasks)
            let done = a.retainedTodos.filter { $0.status == .completed }.count
            piece.header.set(words: String(localized: "Previous tasks"),
                             value: ActivityShelfView.taskProgress(done: done, total: a.retainedTodos.count),
                             spoken: DeviceWord.isMac ? nil : TodoRules.chipWords(a.retainedTodos, previous: true), spinner: nil)
            previousBody.update(a.retainedTodos, historical: true)
            // A list with nothing left to do can be put away (here only; nothing is sent).
            let finished = a.retainedTodos.allSatisfy { $0.status == .completed || $0.status == .cancelled }
            piece.header.showsMore = finished
            let key = hideKey(a.retainedTodos)
            piece.header.more.menu = finished ? UIMenu(children: [
                UIAction(title: String(localized: "Hide Previous Tasks"), image: UIImage(systemName: "eye.slash")) { [weak self] _ in self?.hide(key, .previousTasks) },
            ]) : nil
        }
        if let chip = browserChip {                             // [browser]
            let piece = pieceView(.browser)
            piece.header.leadingIcon.image = UIImage(systemName: chip.asking ? "exclamationmark.circle.fill" : "safari")
            piece.header.leadingIcon.tintColor = chip.asking ? ChatPalette.orange : ChatPalette.label2
            piece.header.leadingIcon.isHidden = false
            piece.header.set(words: chip.words, spinner: nil)
            piece.header.accessibilityHint = String(localized: "Opens the bot’s browser")
            piece.header.accessibilityValue = nil
        }
        if let chip = phoneChip {                               // [phone-calls]
            let piece = pieceView(.phone)
            piece.header.leadingIcon.image = UIImage(systemName: chip.asking ? "exclamationmark.circle.fill" : "phone.fill")
            piece.header.leadingIcon.tintColor = chip.asking ? PhoneCardColors.attention : ChatPalette.green
            piece.header.leadingIcon.isHidden = false
            piece.header.set(words: chip.words, spinner: nil)
            piece.header.accessibilityHint = String(localized: "Opens the call")
            piece.header.accessibilityValue = nil
        }
        let nextSummary = ActivityPill(entries: present.map { kind in
            let piece = pieceView(kind)
            // The pill's own short words for each category; the row's title and value are for the overview.
            var words = piece.header.label.text ?? String(localized: "Activity")
            var accessibilityWords = piece.header.spokenWords
            var running = piece.header.spinner != nil
            var attention = false
            var historical = false
            switch kind {
            case .background:
                words = foldedJob.title ?? String(localized: "\(backgroundTasks.count) background")
                accessibilityWords = words
                running = !backgroundTasks.isEmpty
            case .teammates:
                attention = teammateSummary.needsAttention
                running = teammateSummary.isWorking
                words = teammateSummary.pillWords
                accessibilityWords = teammateSummary.accessibilityWords
            case .subagents:
                words = live.isEmpty ? HelperStatusRows.Group.summary(shown) : live.count == 1 ? String(localized: "1 helper") : String(localized: "\(live.count) helpers")
                historical = live.isEmpty
                if !unreadFailures.isEmpty {
                    attention = true
                    words = unreadFailures.count == 1 ? String(localized: "1 helper failed") : String(localized: "\(unreadFailures.count) helpers failed")
                }
            case .goal:
                if let goal {
                    words = ControlRules.chipWords(goal).components(separatedBy: " · ").first ?? String(localized: "Goal")
                    historical = goal.status == .done
                    attention = ControlRules.tone(goal) == .blocked || ControlRules.tone(goal) == .waiting
                    if attention { words = ControlRules.tone(goal) == .blocked ? String(localized: "Goal blocked") : String(localized: "Goal waiting") }
                    if let error = a.control.actionError {
                        attention = true
                        words = String(localized: "Goal needs attention")
                        accessibilityWords = DeviceWord.isMac ? words : accessibilityWords + ", " + error
                    }
                    running = !idle && goal.status == .active && !attention
                }
            case .browser:
                attention = browserChip?.asking == true
                if attention { words = String(localized: "Browser needs you") }
                running = !idle && !attention
            case .phone:
                // [phone-calls] A call outlives the reply that started it, so it shows with the chat idle too.
                attention = phoneChip?.asking == true
                words = phoneChip?.words ?? String(localized: "On a call")
                running = !attention
            case .tasks:
                running = phase.running && !phase.paused && a.liveTodos?.contains(where: { $0.status == .inProgress }) == true
                words = DeviceWord.isMac ? accessibilityWords : TodoRules.chipWords(a.liveTodos ?? [], previous: false)
                historical = !finishing && a.liveTodos?.allSatisfy { $0.status == .completed || $0.status == .cancelled } == true
            case .previousTasks:
                words = DeviceWord.isMac ? accessibilityWords : TodoRules.chipWords(a.retainedTodos, previous: false)
                historical = a.retainedTodos.allSatisfy { $0.status == .completed || $0.status == .cancelled }
            }
            return .init(kind: kind, words: words, isRunning: running, needsAttention: attention,
                         accessibilityWords: accessibilityWords, isHistorical: historical)
        }, parentIsRunning: p.statusIsWorking && !phase.paused)
        if DeviceWord.isMac, idle, shelf.shouldFoldOnCompletion(next: nextSummary),
           !chat.hasPromptDock, !subagentsBody.isEditingSteer, ended == nil {
            // Automatic dismissal is not an acknowledgement of an unread failure.
            foldShelf()
        }
        let keepReview = DeviceWord.isMac && idle && shelf.keepsReviewEntry(next: nextSummary)
        shelf.summary = nextSummary
        shelf.allowsBackgroundSheet = chat.traitCollection.userInterfaceIdiom == .phone
        shelf.summaryIcon = opensCallDirectly   // [phone-calls]
            ? (phoneChip?.asking == true ? "exclamationmark" : "phone.fill",
               phoneChip?.asking == true ? PhoneCardColors.attention : ChatPalette.green) : nil
        if !keepReview && !shelf.summary.shouldShow(keepingDetailsOpen: shelf.expanded && !openPieces.isEmpty) {
            present.removeAll()
            openPieces.removeAll()
            shelf.summary.entries.removeAll()
            shelf.expanded = false
        }
        // Timers tick while the chat is attached and the subagents, background, or teammates card is open.
        let subagentsOpen = present.contains(.subagents) && (openPieces.contains(.subagents)
            || (shelf.expanded && openPieces.isEmpty && !shelf.work.isEmpty && !shelf.summary.needsAttention))
        let backgroundOpen = openPieces.contains(.background) && present.contains(.background)
        let teammatesOpen = openPieces.contains(.teammates) && present.contains(.teammates)
        if attached && (subagentsOpen || backgroundOpen || teammatesOpen) {
            ActivityClock.shared.subscribe(self) { [weak self] in
                guard let self else { return }
                let now = Date().timeIntervalSince1970
                if subagentsOpen { self.subagentsBody.tick(now: now) }
                if self.openPieces.contains(.background) { self.backgroundBody.tick(now: now) }
                if self.openPieces.contains(.teammates) { self.teammatesBody.tick(now: now) }
            }
        } else {
            ActivityClock.shared.unsubscribe(self)
        }
        layoutShelf(present: present, animated: animated)
        if DeviceWord.isMac { dismissView.sync() }
        updateHelpersPanel()
        refreshHelperStatusSheet()
        // A child that ended takes its open detail with it: the tail read stops too (§4.4).
        reportVisibility()
    }

    private func layoutShelf(present: Set<ShelfPieceKind>, animated: Bool) {
        guard let chat, let view = chat.view else { return }
        shelf.setNeedsLayout()          // words may have changed (a chip's width)
        let motion = animated && view.window != nil && chat.shelfMayAnimate && !InkBotMotion.reduced
        for kind in ShelfPieceKind.allCases {
            guard let piece = shelf.pieces[kind] else { continue }
            let show = present.contains(kind)
            if show {
                piece.setOpen(openPieces.contains(kind), animated: false)
                piece.setPreview(shelf.expanded && openPieces.isEmpty && !shelf.summary.needsAttention
                    && !shelf.work.isEmpty && (kind == .tasks || kind == .previousTasks || kind == .subagents))
                piece.setPresent(true, animated: false)
            } else if piece.isPresent {
                piece.setPreview(false)
                piece.setOpen(false, animated: false)
                piece.setPresent(false, animated: false)
            }
        }
        shelf.maxCardHeight = maxCardHeight()
        shelf.maxHeight = shelfRoom()
        let width = shelfWidth
        let height = shelf.height(for: width)
        let changed = abs((shelfHeight?.constant ?? 0) - height) > 0.25
        #if DEBUG
        if changed { motionProbe?.note("shelf \(shelfHeight?.constant ?? 0) → \(height) present=\(present.map(\.rawValue).sorted())") }
        #endif
        setShelfConstant(height)
        updateJumpButton(shelfHeight: height)
        let apply = {
            self.shelfChanging = true
            self.shelf.setNeedsLayout()
            view.layoutIfNeeded()
            self.shelf.layoutIfNeeded()
            self.shelfChanging = false
        }
        if motion && changed {
            let spring = UISpringTimingParameters(dampingRatio: 1)
            let animator = UIViewPropertyAnimator(duration: InkBotMotion.move, timingParameters: spring)   // motion-ok: `motion` is false under Reduce Motion
            animator.addAnimations(apply)
            animator.startAnimation()
        } else if changed {
            UIView.performWithoutAnimation(apply)
        } else {
            // Counts and elapsed times do not restart a shelf spring on every poll.
            UIView.performWithoutAnimation { shelf.layoutIfNeeded() }
        }
    }

    /// The shelf's width: the chat's, less the composer row's side inset on each side.
    private var shelfWidth: CGFloat { max(0, (chat?.view.bounds.width ?? 0) - 2 * sideInset) }

    /// The composer row's side inset changed (the keyboard came or went): the shelf follows it, in the same pass.
    func setSideInset(_ side: CGFloat) {
        guard installed, abs(side - sideInset) > 0.25 else { return }
        sideInset = side
        shelfSides.forEach { $0.constant = side }
        let height = shelf.height(for: shelfWidth)
        if abs((shelfHeight?.constant ?? 0) - height) > 0.25 {
            setShelfConstant(height)
            updateJumpButton(shelfHeight: height)
        }
        shelf.setNeedsLayout()
    }

    /// The most the shelf may take: from what it sits on up to 6 pt under the status line, less a strip of transcript
    /// that stays in sight (opened cards give way to it first; folded chips never shrink).
    private func shelfRoom() -> CGFloat {
        guard let view = chat?.view else { return .greatestFiniteMagnitude }
        guard let base = shelfBase, base.frame.maxY > 0 else { return .greatestFiniteMagnitude }
        let limit = view.safeAreaInsets.top - dp(4) + ChatMetrics.statusLineHeight + dp(6) + Self.minTranscript
        return max(0, base.frame.minY + shelfFootConstant - limit)
    }

    /// About three lines of the transcript's text (at most 160 pt): with several live pieces, large text or the keyboard
    /// up, the shelf never covers the whole chat.
    private static var minTranscript: CGFloat {
        min(160, (InkBotFont.preferred(.body).lineHeight * 3).rounded(.up) + 16)
    }

    /// 40 % of the chat's visible height; 60 % with a child's detail open and the keyboard down (§4.1). The Steer field
    /// focused counts as the keyboard up, except on the Mac, which has no keyboard to come up: there the card kept
    /// folding to 40 % under the pointer the moment its Steer field was clicked (stress test 2026-10-31).
    private func maxCardHeight() -> CGFloat {
        guard let chat, let view = chat.view else { return 200 }
        let top = view.safeAreaInsets.top + ChatMetrics.statusLineHeight
        let visible = max(200, chat.composer.frame.minY - top)
        let keyboardUp = view.keyboardLayoutGuide.layoutFrame.height > view.safeAreaInsets.bottom + dp(20)
            || (subagentsBody.isEditingSteer && !DeviceWord.isMac)
        let detailOpen = (openPieces.contains(.subagents) && selectedSubagent != nil)
            || (openPieces.contains(.background) && selectedBackground != nil)
        // Wide (the Mac, iPad) has the room: the list and its page take up to 70 %.
        let open: CGFloat = shelfWidth >= SubagentsBody.wideWidth ? 0.7 : 0.6
        return (visible * (detailOpen && !keyboardUp ? open : 0.4)).rounded()
    }

    /// Every layout pass of the chat (the keyboard's included): an opened card's cap follows the room left, in the same
    /// pass, so the card shrinks with the keyboard's own animation instead of ending under the bar and snapping later.
    func layoutChanged() {
        // UX study #230: folded chips follow the room too (they keep to one line, then scroll).
        guard installed, !inLayoutChange, let chat else { return }
        placeShelfFoot()                 // [tasks-first] the composer moved under a task's view: the shelf follows
        guard shelf.hasActivity else { return }
        let cap = maxCardHeight(), room = shelfRoom()
        guard abs(cap - shelf.maxCardHeight) > 0.5 || abs(room - shelf.maxHeight) > 0.5 else { return }
        inLayoutChange = true
        defer { inLayoutChange = false }
        shelf.maxCardHeight = cap
        shelf.maxHeight = room
        let height = shelf.height(for: shelfWidth)
        guard abs((shelfHeight?.constant ?? 0) - height) > 0.25 else { shelf.setNeedsLayout(); shelf.layoutIfNeeded(); return }
        setShelfConstant(height)
        updateJumpButton(shelfHeight: height)
        shelfChanging = true
        chat.view.layoutIfNeeded()
        shelf.layoutIfNeeded()
        shelfChanging = false
        revealSteerRow()
    }

    /// Current shelf height constraint constant, gap above its base, and horizontal width for jump button placement.
    var shelfHeightValue: CGFloat { shelfHeight?.constant ?? 0 }
    var currentShelfGap: CGFloat { shelfGap }
    var currentShelfWidth: CGFloat { shelfWidth }

    private func updateJumpButton(shelfHeight: CGFloat) {
        placeShelfFoot()
        chat?.placeJumpButton()
    }

    /// [tasks-first] Owner 2026-11-23 ("This looks a little high"): over a task's or goal's view the chat's own message
    /// box stands aside (alpha 0, still laid out) and the view's one-line box (`TaskMessageLine`, shorter) sits at the
    /// composer's foot. The shelf stood on the hidden box and the queue card, so a chip like "Browsing example.com"
    /// floated about 50 pt over the visible box, across the page's last lines. While covered it stands on the cover's
    /// own box (`coverFootHeight` over the composer's foot) instead.
    private var shelfFootConstant: CGFloat {
        guard let chat, chat.transcriptCovered, let base = shelfBase, base.superview != nil, chat.composer.frame.maxY > 0 else { return -shelfGap }
        let baseTop = base.convert(base.bounds, to: chat.view).minY
        let floor = chat.composer.frame.maxY - chat.coverFootHeight
        return -shelfGap + max(0, floor - baseTop)
    }

    private func placeShelfFoot() {
        let foot = shelfFootConstant
        if abs((shelfBottom?.constant ?? 0) - foot) > 0.25 { shelfBottom?.constant = foot }
    }

    /// The shelf's height constraint, and what it takes over the box it stands on (`ChatViewController.onShelfRoom`).
    private func setShelfConstant(_ height: CGFloat) {
        shelfHeight?.constant = height
        let room = height > 0.5 ? (height + shelfGap).rounded(.up) : 0
        if abs(room - lastShelfRoom) > 0.5 {
            lastShelfRoom = room
            chat?.onShelfRoom?(room)
        }
    }
    /// What the shelf takes over its box now (0 with no chips).
    private(set) var lastShelfRoom: CGFloat = 0

    /// The chat's transcript was covered or uncovered (a task's or goal's view), or the cover's box changed height.
    func coverChanged() {
        guard installed else { return }
        placeShelfFoot()
    }

    /// The shelf's foot over what it sits on. [Mac AAA 2026-11-17] On the Mac the pill's glass (5 pt inside its 44 pt
    /// tap area) and an opened card both stand 8 pt clear of the message box, as the Commands panel and the arrow do:
    /// the pill stood 10 pt over the box and the arrow 15.
    private var shelfGap: CGFloat {
        if compactWorkVisible { return 4 } // Plus the 4 pt glass inset inside the tap target.
        guard DeviceWord.isMac else { return ActivityShelfView.gap }
        return ChatMetrics.macFloatGap - (shelf.expanded ? 0 : ActivityShelfView.pillMargin)
    }

    /// While the Steer field is focused, the card (shrunk to its keyboard cap) keeps the Steer row in sight inside its
    /// one scroller; called in the layout pass that shrinks it, so the scroll rides the keyboard's animation.
    private func revealSteerRow() {
        guard subagentsBody.isEditingSteer, let piece = shelf.pieces[.subagents], piece.isOpen else { return }
        piece.layoutIfNeeded()              // the scroller's frame follows the card's new height first
        piece.scroll.layoutIfNeeded()
        guard let row = subagentsBody.steerRowFrame(in: piece.scroll) else { return }
        let scroll = piece.scroll
        let visible = scroll.bounds.height
        let top = row.minY - 8, bottom = row.maxY + 8
        var y = scroll.contentOffset.y
        if bottom > y + visible { y = bottom - visible }
        if top < y { y = top }
        y = max(0, min(y, scroll.contentSize.height - visible))
        if abs(y - scroll.contentOffset.y) > 0.5 { scroll.contentOffset.y = y }
        #if DEBUG
        motionProbe?.note("steer row \(row) scroll bounds=\(piece.scroll.bounds) content=\(piece.scroll.contentSize) piece=\(piece.bounds)")
        #endif
    }

    /// A tapped background job's row or detail back row comes into sight inside the card's scroller.
    private func revealSelectedBackground() {
        guard let piece = shelf.pieces[.background], piece.isOpen else { return }
        piece.layoutIfNeeded()
        piece.scroll.layoutIfNeeded()
        guard let frame = backgroundBody.selectedFrame(in: piece.scroll) else { return }
        let scroll = piece.scroll
        let visible = scroll.bounds.height
        var y = scroll.contentOffset.y
        if frame.maxY + dp(8) > y + visible { y = frame.maxY + dp(8) - visible }
        if frame.minY - dp(8) < y { y = frame.minY - dp(8) }
        y = max(0, min(y, scroll.contentSize.height - visible))
        if abs(y - scroll.contentOffset.y) > 0.5 { scroll.setContentOffset(CGPoint(x: 0, y: y), animated: !InkBotMotion.reduced) }
    }

    /// A tapped child's row and its detail (right under it) come into sight inside the card's one scroller: the row's
    /// top first, then as much of the detail as fits.
    private func revealSelectedChild() {
        guard let piece = shelf.pieces[.subagents], piece.isOpen else { return }
        piece.layoutIfNeeded()
        piece.scroll.layoutIfNeeded()
        guard let frame = subagentsBody.selectedFrame(in: piece.scroll) else { return }
        let scroll = piece.scroll
        let visible = scroll.bounds.height
        var y = scroll.contentOffset.y
        if frame.maxY + dp(8) > y + visible { y = frame.maxY + dp(8) - visible }
        if frame.minY - dp(8) < y { y = frame.minY - dp(8) }
        y = max(0, min(y, scroll.contentSize.height - visible))
        if abs(y - scroll.contentOffset.y) > 0.5 { scroll.setContentOffset(CGPoint(x: 0, y: y), animated: !InkBotMotion.reduced) }
    }

    var compactWorkVisible: Bool {
        !DeviceWord.isMac && chat?.traitCollection.userInterfaceIdiom == .phone && shelf.hasActivity && shelf.showsWorkCapsule
    }

    /// The topmost dock piece (for the transcript's inset and the placeholder).
    func dockTop(base: CGFloat) -> CGFloat {
        guard (shelfHeight?.constant ?? 0) > 0 else { return base }
        // [pill-card-floats] Owner 2026-11-18 (Mac, the card open: "a bar of black all the way, full width behind them.
        // That bar of black needs to go away"): the opened card lifted the transcript by its whole height, leaving an
        // empty band across the chat under the newest message. On the Mac the card floats over the rows as the folded
        // pill does when they scroll; only the folded pill's room is kept, so the newest message never sits under it.
        if DeviceWord.isMac, shelf.expanded {
            return min(base, shelf.frame.maxY - shelf.foldedHeight)
        }
        return min(base, shelf.frame.minY)
    }

    // MARK: The inspector's Helpers tab (Mac)

    private func rememberHelpers(_ activity: ChatActivity) {
        for child in activity.subagents where child.status.isTerminal {
            retainedHelpers[child.id] = child
        }
        for child in activity.unreadHelperFailures where child.status.isTerminal {
            retainedHelpers[child.id] = child
        }
        retainedHelperTails.merge(activity.tails) { _, latest in latest }
    }

    /// The request's one status line opens every batch, with the same controls and drafts as the shelf/inspector.
    func presentHelpers(requestID: String) {
        guard let chat,
              let group = HelperStatusRows.Plan(chat.input()).group(requestID: requestID),
              chat.presentedViewController == nil else { return }
        Haptics.play(.selection)
        if !DeviceWord.isMac { chat.view.endEditing(true) }
        let page = HelperStatusSheetViewController(reports: chat.helperReportsPage(group.opened))
        helperStatusSheet = page
        helperRequestID = requestID
        helperSheetSelected = nil
        page.body.onSelect = { [weak self] id in
            guard let self else { return }
            if id != self.helperSheetSelected { self.acknowledgeHelperFailure(self.helperSheetSelected) }
            self.helperSheetSelected = id
            self.refreshHelperStatusSheet()
            self.reportVisibility()
        }
        page.body.onDraftChange = { [weak self] id, text in self?.steerDrafts[id] = text }
        page.body.onSteer = { [weak self] id, text in self?.steer(id, text) }
        page.body.onStop = { [weak self] id in self?.stopChild(id) }
        page.onLayout = { [weak self] in self?.refreshHelperStatusSheet() }
        page.onVisibilityChange = { [weak self, weak page] in
            guard let self else { return }
            if page?.isVisible != true { self.acknowledgeHelperFailure(self.helperSheetSelected) }
            self.reportVisibility()
        }
        page.loadViewIfNeeded()
        refreshHelperStatusSheet()
        presentActivityDetail(page, title: String(localized: "Helpers"), in: chat) { row in
            guard case .backgroundResult(let line) = row.kind else { return false }
            return line.helperRequestID == requestID
        }
    }

    private func refreshHelperStatusSheet() {
        guard let chat, let page = helperStatusSheet, let requestID = helperRequestID,
              let group = HelperStatusRows.Plan(chat.input()).group(requestID: requestID) else { return }
        if let selected = helperSheetSelected, !group.helpers.contains(where: { $0.id == selected }) {
            acknowledgeHelperFailure(selected)
            helperSheetSelected = nil
        }
        let selected = helperSheetSelected
        let native = selected.flatMap { id in provider?.activity.subagents.first { $0.id == id && !$0.isDelegateStandIn } }
        let draft = selected.flatMap { steerDrafts[$0] } ?? ""
        let feedback = selected.flatMap { steerFeedback[$0] }
        let busy = selected.map { steerBusy.contains($0) } ?? false
        let tail = selected.flatMap { provider?.activity.tails[$0] ?? retainedHelperTails[$0] }
        let width = max(240, page.view.bounds.width - dp(32))
        page.update(title: group.title, reports: group.opened)
        page.body.update(children: group.helpers, selected: selected, tail: tail, draft: draft, feedback: feedback,
                         busy: busy, wide: false, width: width, now: Date().timeIntervalSince1970)
        // Cached or reconstructed rows have no controllable live gateway child. Their reports remain available.
        let canControl = native?.isLive == true && provider?.activityStore != nil
        for case let detail as SubagentDetailView in page.body.allSubviews {
            detail.field.isEnabled = canControl
            detail.send.isEnabled = canControl && !busy && !(detail.field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            detail.stop.isEnabled = canControl && !busy
        }
    }

    private func acknowledgeHelperFailure(_ id: String?) {
        guard let id, unreadHelperFailures[id] != nil || provider?.activity.unreadHelperFailures.contains(where: { $0.id == id }) == true else { return }
        if let p = provider, let store = p.activityStore, let rid = p.activityRuntimeId ?? p.activity.runtimeId {
            store.acknowledgeHelperFailure(runtimeId: rid, subagentId: id)
        } else {
            readHelperFailures.insert(id)
        }
        unreadHelperFailures.removeValue(forKey: id)
    }

    /// [mac-layout] Owner 2026-11-03 (the Mac layout study): the chat's helpers in the inspector, this turn's, finished
    /// ones too, as the card above the composer lists them: the list, then a helper's page (Steer, Stop, its steps).
    private weak var helpersPanel: HelpersPanelController?
    private var panelSelected: String?

    func makeHelpersPanel() -> UIViewController {
        let panel = HelpersPanelController()
        panel.body.onSelect = { [weak self] id in
            guard let self else { return }
            self.panelSelected = id
            self.updateHelpersPanel()
            self.reportVisibility()
        }
        panel.body.onDraftChange = { [weak self] id, text in self?.steerDrafts[id] = text }
        panel.body.onSteer = { [weak self] id, text in self?.steer(id, text) }
        panel.body.onStop = { [weak self] id in self?.stopChild(id) }
        panel.onShown = { [weak self] in self?.reportVisibility() }
        helpersPanel = panel
        #if DEBUG
        if let id = UserDefaults.standard.string(forKey: "InkBotDemoHelperOpen") { panelSelected = id }   // shots
        #endif
        updateHelpersPanel()
        return panel
    }

    private func updateHelpersPanel() {
        guard let panel = helpersPanel, let p = provider else { return }
        let helpers = p.activity.subagents.filter { $0.isLive || !$0.isDelegateStandIn }
        if let sel = panelSelected, !helpers.contains(where: { $0.id == sel }) { panelSelected = nil }
        let sel = panelSelected
        let draft = sel.flatMap { steerDrafts[$0] } ?? ""
        let feedback = sel.flatMap { steerFeedback[$0] }
        let busy = sel.map { steerBusy.contains($0) } ?? false
        let tail = sel.flatMap { p.activity.tails[$0] }
        panel.show(helpers.isEmpty ? nil : {
            panel.body.update(children: helpers, selected: sel, tail: tail, draft: draft, feedback: feedback, busy: busy,
                              wide: false, width: panel.view.bounds.width, now: Date().timeIntervalSince1970)
        })
    }

    // MARK: Subagents card (§4.1, §4.3)

    private func openWorkProgress() {
        guard let chat, chat.presentedViewController == nil, progressPage == nil else { return }
        let page = WorkProgressPage()
        progressPage = page
        page.body.onSelect = { [weak self, weak page] id in
            guard let self, let page else { return }
            if id != page.selected { self.acknowledgeHelperFailure(page.selected) }
            page.selected = id
            self.updateShelf(animated: false)
            self.reportVisibility()
        }
        page.body.onDraftChange = { [weak self] id, text in self?.steerDrafts[id] = text }
        page.body.onSteer = { [weak self] id, text in self?.steer(id, text) }
        page.body.onStop = { [weak self, weak page] id in
            guard let page, page.presentedViewController == nil else { return }
            let alert = UIAlertController(title: String(localized: "Stop this helper?"), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(UIAlertAction(title: String(localized: "Stop"), style: .destructive) { [weak self, weak page] _ in
                guard page?.selected == id, self?.provider?.activity.liveSubagents.contains(where: { $0.id == id && !$0.isDelegateStandIn }) == true else { return }
                self?.stopChild(id)
            })
            page.present(alert, animated: true)
        }
        page.onJobs = { [weak self, weak page] in page?.dismiss(animated: true) { self?.openBackgroundTasks() } }
        page.onClose = { [weak self, weak page] in
            guard let self, self.progressPage === page else { return }
            self.progressPage = nil
            self.acknowledgeHelperFailure(page?.selected)
            self.reportVisibility()
        }
        page.loadViewIfNeeded()
        self.updateShelf(animated: false)
        chat.present(page, animated: !InkBotMotion.reduced)
    }

    private func wireSubagents() {
        subagentsBody.onSelect = { [weak self] id in
            guard let self else { return }
            if id != self.selectedSubagent { self.acknowledgeOpenHelperFailure() }
            if id != nil { self.openPieces = [.subagents] }
            self.selectedSubagent = id
            self.updateShelf(animated: true)
            if id != nil { DispatchQueue.main.async { [weak self] in self?.revealSelectedChild() } }
        }
        subagentsBody.onDraftChange = { [weak self] id, text in self?.steerDrafts[id] = text }
        subagentsBody.onSteer = { [weak self] id, text in self?.steer(id, text) }
        subagentsBody.onStop = { [weak self] id in self?.stopChild(id) }
        // Focusing the Steer field lowers the card's cap to 40 % (the keyboard comes up with it; not on the Mac).
        subagentsBody.onEditingChange = { [weak self] in
            guard let self else { return }
            self.updateShelf(animated: true)
            if self.subagentsBody.isEditingSteer { DispatchQueue.main.async { [weak self] in self?.revealSteerRow() } }
        }
    }

    private func acknowledgeOpenHelperFailure() {
        guard openPieces.contains(.subagents), let id = selectedSubagent,
              unreadHelperFailures[id] != nil else { return }
        if let p = provider, let store = p.activityStore, let rid = p.activityRuntimeId ?? p.activity.runtimeId {
            store.acknowledgeHelperFailure(runtimeId: rid, subagentId: id)
        } else {
            readHelperFailures.insert(id)
        }
        unreadHelperFailures.removeValue(forKey: id)
    }

    private func steer(_ id: String, _ text: String) {
        guard let p = provider, let store = p.activityStore, let rid = p.activityRuntimeId else { return }
        steerBusy.insert(id)
        updateShelf(animated: false)
        Task { [weak self] in
            let outcome = await store.steer(runtimeId: rid, subagentId: id, text: text)
            guard let self else { return }
            self.steerBusy.remove(id)
            if outcome == .queued {
                self.steerDrafts[id] = ""
                self.subagentsBodyClearField()
                self.steerFeedback[id] = .init(text: String(localized: "Queued for the next checkpoint"), isError: false)
                Haptics.play(.success)
            } else {
                self.rejected(id)
            }
            self.updateShelf(animated: true)
        }
    }

    private func subagentsBodyClearField() {
        // The field clears after a queued steer (it keeps the draft otherwise).
        if let body = progressPage?.body {
            for case let detail as SubagentDetailView in body.allSubviews { detail.field.text = ""; detail.refreshSend() }
        }
        for case let detail as SubagentDetailView in subagentsBody.allSubviews { detail.field.text = ""; detail.refreshSend() }
        if let body = helpersPanel?.body {
            for case let detail as SubagentDetailView in body.allSubviews { detail.field.text = ""; detail.refreshSend() }
        }
        if let body = helperStatusSheet?.body {
            for case let detail as SubagentDetailView in body.allSubviews { detail.field.text = ""; detail.refreshSend() }
        }
    }

    private func stopChild(_ id: String) {
        guard let p = provider, let store = p.activityStore, let rid = p.activityRuntimeId,
              steerBusy.insert(id).inserted else { return }
        if DeviceWord.isMac { steerFeedback.removeValue(forKey: id) }
        updateShelf(animated: false)
        Task { [weak self] in
            let found = await store.interrupt(runtimeId: rid, subagentId: id)
            guard let self else { return }
            self.steerBusy.remove(id)
            if !found {
                self.rejected(id)
            } else if !DeviceWord.isMac {
                self.steerFeedback[id] = .init(text: String(localized: "Stop requested"), isError: false)
            }
            self.updateShelf(animated: true)
        }
    }

    private func rejected(_ id: String) {
        let words = String(localized: "The helper didn’t accept your message.")
        steerFeedback[id] = .init(text: words, isError: true)
        Haptics.play(.error)
        InkBotAnnounce.say(words)
    }

    // MARK: Goal card (§6.3, §6.4)

    private func wireGoal() {
        goalBody.onDetails = { [weak self] in self?.showGoalDetails() }
        goalBody.onAddCriterion = { [weak self] in self?.addCriterion() }
        goalBody.onClearCriteria = { [weak self] in
            self?.confirm(title: String(localized: "Clear All Criteria?"), message: String(localized: "Every criterion is removed from this goal."),
                          action: String(localized: "Clear All Criteria")) { self?.run("subgoal.clear", [:]) }
        }
        goalBody.onRemoveCriterion = { [weak self] index in
            let subgoals = self?.provider?.activity.goal?.subgoals ?? []
            let text = index >= 1 && index <= subgoals.count ? subgoals[index - 1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let shown = text.count > 80 ? String(text.prefix(80)) + "…" : text
            self?.confirm(title: String(localized: "Remove Criterion \(index)?"),
                          message: shown.isEmpty ? String(localized: "It is removed from this goal.") : String(localized: "“\(shown)” is removed from this goal."),
                          action: String(localized: "Remove Criterion \(index)")) { self?.run("subgoal.remove", ["index": .number(Double(index))]) }
        }
        goalBody.onDismissError = { [weak self] in
            guard let p = self?.provider, let rid = p.activityRuntimeId else { return }
            p.activityStore?.setControlError(runtimeId: rid, nil)
        }
    }

    private func goalMenu(_ goal: GoalSnapshot, entry: ControlEntry) -> UIMenu {
        let busy = entry.pendingAction != nil
        var items: [UIMenuElement] = []
        func item(_ title: String, _ symbol: String, destructive: Bool = false, _ handler: @escaping () -> Void) -> UIAction {
            let a = UIAction(title: title, image: UIImage(systemName: symbol), attributes: destructive ? [.destructive] : []) { _ in handler() }
            if busy { a.attributes.insert(.disabled) }
            return a
        }
        if ControlRules.hasDetails(goal) { items.append(item(String(localized: "View Details"), "info.circle") { [weak self] in self?.showGoalDetails() }) }
        if goal.status != .done { items.append(item(String(localized: "Add Criterion"), "plus") { [weak self] in self?.addCriterion() }) }
        if goal.waitBarrier != nil {
            items.append(item(String(localized: "Resume Now"), "play") { [weak self] in self?.run("goal.unwait", [:]) })
            items.append(item(String(localized: "Pause Goal"), "pause") { [weak self] in self?.run("goal.pause", [:]) })
        } else if goal.status == .active {
            items.append(item(String(localized: "Pause Goal"), "pause") { [weak self] in self?.run("goal.pause", [:]) })
        } else if goal.status == .paused {
            items.append(item(String(localized: "Resume Goal"), "play") { [weak self] in self?.run("goal.resume", [:]) })
        }
        if goal.status == .done {
            // A done goal can leave the shelf without clearing it on the gateway (here only, while the app runs).
            let key = hideKey(goal)
            items.append(UIAction(title: String(localized: "Hide Goal"), image: UIImage(systemName: "eye.slash")) { [weak self] _ in self?.hide(key, .goal) })
        }
        items.append(item(String(localized: "Clear Goal"), "trash", destructive: true) { [weak self] in
            self?.confirm(title: String(localized: "Clear Goal?"), message: String(localized: "The goal and its criteria are removed. This can’t be undone."),
                          action: String(localized: "Clear Goal")) { self?.run("goal.clear", [:]) }
        })
        return UIMenu(children: items)
    }

    private func showGoalDetails() {
        guard let chat, let goal = provider?.activity.goal else { return }
        chat.present(ChatSheet.wrap(GoalDetailsViewController(goal: goal), title: String(localized: "Goal Details")), animated: true)
    }

    private func addCriterion() {
        guard let chat else { return }
        let alert = UIAlertController(title: String(localized: "Add Criterion"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = String(localized: "Enter criterion text…")
            field.accessibilityIdentifier = "goal.criterion-field"
        }
        let add = UIAlertAction(title: String(localized: "Add"), style: .default) { [weak self, weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { return }
            self?.run("subgoal.add", ["text": .string(text)])
        }
        add.isEnabled = false
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(add)
        #if targetEnvironment(macCatalyst)
        alert.preferredAction = nil
        #else
        alert.preferredAction = add
        #endif
        if let field = alert.textFields?.first {
            field.addAction(UIAction { [weak field, weak add, weak alert] _ in
                let ok = !(field?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                add?.isEnabled = ok
                #if targetEnvironment(macCatalyst)
                alert?.preferredAction = ok ? add : nil
                #endif
            }, for: .editingChanged)
        }
        chat.present(alert, animated: true)
    }

    private func confirm(title: String, message: String, action: String, _ run: @escaping () -> Void) {
        guard let chat else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: .destructive) { _ in run() })
        chat.present(alert, animated: true)
    }

    private func run(_ action: String, _ args: [String: JSONValue]) {
        guard let p = provider, let store = p.activityStore, let rid = p.activityRuntimeId else { return }
        Task { [weak self] in
            do {
                let dispatch = try await store.runControl(runtimeId: rid, action: action, args: args)
                guard let self, let chat = self.chat else { return }
                if dispatch.type == "send", let message = dispatch.message, !message.isEmpty {
                    let busy = chat.session.isRunning
                    p.sendHidden(message, display: dispatch.display)
                    if busy {
                        InkBotAnnounce.say(String(localized: "Goal resumed. It continues after the current reply."))
                    }
                }
                Haptics.play(.success)   // once the goal took it, as a steer
                InkBotAnnounce.say(String(localized: "Action succeeded"))
            } catch {
                Haptics.play(.error)
            }
        }
    }
}

extension ChatActivityController: UIContextMenuInteractionDelegate {
    /// Long-press anywhere on the goal card: the same actions as its ⋯.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let p = provider, let goal = p.activity.goal, openPieces.contains(.goal) else { return nil }
        let menu = goalMenu(goal, entry: p.activity.control)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }
}

private extension UIView {
    var allSubviews: [UIView] { subviews + subviews.flatMap(\.allSubviews) }
}

// MARK: - Hooks the chat screen adopts

extension ChatViewController: ActivityCellDelegate, ChatCellMenuExtending {
    func activityCellOpenStep(rowId: String, call: ToolCall) {
        guard let row = activityRow(id: rowId) else { return }
        activity.presentStep(messageId: row.messageId, call: call)
    }

    func activityCellLoadImage(path: String, maxPixel: Int) async throws -> UIImage {
        if let cached = ActivityMedia.cachedThumbnail(path: path, maxPixel: maxPixel) { return cached }
        guard let live = session as? LiveChatSession else { throw CancellationError() }
        let image = try await ActivityMedia.loadImage(live.client, path, live.profile, live.readSessionId, maxPixel)
        ActivityMedia.keepThumbnail(image, path: path, maxPixel: maxPixel)
        return image
    }

    func activityCellOpenImage(_ image: UIImage, path: String, from view: UIView) {
        var full: (() async throws -> UIImage)?
        var context: MediaContext?
        if let live = session as? LiveChatSession {
            let client = live.client, profile = live.profile, sid = live.readSessionId
            full = { try await ActivityMedia.loadFull(client, path, profile, sid) }
            context = MediaContext(accountId: client.account.id, profile: profile, storedSessionId: sid)
        }
        ActivityMedia.present(from: view, image: image, path: path, context: context, loadFull: full)
    }

    func activityCellImageFailed(rowId: String, path: String, retry: Bool) {
        guard let messageId = activityRow(id: rowId)?.messageId else { return }
        activity.imageFailed(path: path, messageId: messageId, retry: retry)
    }

    func chatCellMenuItems(rowId: String) -> [UIMenuElement] {
        guard let messageId = activityRow(id: rowId)?.messageId, let item = activity.stepsMenuItem(forMessage: messageId) else { return [] }
        return [item]
    }

    /// [transcript] The files card, or a diff preview's own header: the same opener a bot's own `#file:` link uses
    /// (§12, n20 F10) — a relative path (an edit tool rarely reports an absolute one) resolves against the chat's
    /// folder first, so it opens exactly where the edit landed.
    func activityCellOpenFile(path: String) {
        let folder = (session as? ChatSessionMoreActions)?.workingDirectory
        guard let url = FileLinks.url(ChangedFiles.resolve(path, in: folder)) else { return }
        _ = openFileLink(url)
    }

    /// [transcript] "Review", or a file row's held "Review in Changes": the chat's Changes page. `path` is the edit
    /// tool's own (its folder may differ from the Changes list's repo-relative one — `ChangedFiles.match` allows for
    /// that), so it is passed through unresolved.
    func activityCellReviewChanges(highlighting path: String?) {
        menus?.presentChanges(highlighting: path)
    }

    /// [tasks] "Added to Tasks": the Tasks page, and that task's sheet when a row was tapped.
    func activityCellOpenTask(id: String?) {
        TasksHub.open(taskID: id)
    }

    /// [tasks] "Ask Hermes to Help": this chat's bot is asked to take its part (the task's title and id in the message,
    /// "Help me with “…”" in your bubble).
    func activityCellAskHelp(taskId: String, title: String) {
        AppLog.note("tasks", "chat card asked for help with a task")
        sendFromCard(TodoWords.helpMessage(title: title, id: taskId), display: String(localized: "Help me with “\(title)”"))
    }

    /// [tasks] Its Undo: `DELETE /tasks/{id}` on this chat's gateway.
    func activityCellUndoTasks(ids: [String], done: @escaping (Bool) -> Void) {
        let client = (session as? LiveChatSession)?.client
        Task {
            let ok = await TasksHub.undo(ids, client: client)
            AppLog.note("tasks", "chat undo \(ids.count) → \(ok ? "ok" : "failed")")
            done(ok)
        }
    }

    /// [task-lists] A tap on a bot's offer: `POST /tasks/offers/{id}` on this chat's gateway.
    func activityCellAnswerOffer(id: String, action: TodoOfferAction, list: Bool, done: @escaping (Bool) -> Void) {
        let client = (session as? LiveChatSession)?.client
        Task {
            let ok = await TasksHub.answerOffer(id, action, list: list, client: client)
            AppLog.note("tasks", "chat offer \(action.rawValue) → \(ok ? "ok" : "failed")")
            done(ok)
        }
    }

    /// [goals step 3] A tap on a goal's card: `POST /tasks/offers/{id}` with `plan` / `in_goal`.
    func activityCellAnswerGoalOffer(id: String, action: TodoOfferAction, plan: Bool, inGoal: Bool, done: @escaping (Bool) -> Void) {
        let client = (session as? LiveChatSession)?.client
        Task {
            let ok = await TasksHub.answerOffer(id, action, list: true, plan: plan, inGoal: inGoal, client: client)
            AppLog.note("goals", "chat goal card \(action.rawValue) → \(ok ? "ok" : "failed")")
            done(ok)
        }
    }

    /// [chat-mark-done] Mark Done, Keep Open or Undo on a bot's offer to close a task: the Tasks store's own calls, as on
    /// the task's page. A refused save leaves the card as it was and says why under the bar.
    func activityCellCloseTask(id: String, action: TodoCloseCards.Action, done: @escaping (Bool) -> Void) {
        let client = (session as? LiveChatSession)?.client
        Task {
            let (ok, reason) = await TasksHub.closeTask(id, action, client: client)
            AppLog.note("tasks", "chat close card \(action.rawValue) → \(ok ? "ok" : "failed")")
            if !ok, let reason {
                showNotice(reason, duration: 3, spinner: false)
                InkBotAnnounce.say(reason)
            }
            done(ok)
        }
    }

    /// [goals step 3] Change It: in the goal's own chat the cursor goes to this composer; elsewhere the goal's chat opens.
    func activityCellChangeGoalOffer(goal: String?) {
        guard let goal, goalChatID != goal, TasksHub.openGoal(goal, chat: true) else { focusComposer(); return }
    }

    /// [goals step 3] "2 more ›": every milestone and task on the card, in a sheet.
    func activityCellShowGoalOffer(id: String) {
        guard let offer = TodoOfferStates.live(id).offer else { return }
        let bots = MorePages.context?.bots ?? []
        let sheet = GoalOfferAllSheet.make(offer, goal: TodoOfferStates.goal(offer.goal)) { PagesNames.botName($0 ?? "default", bots: bots) }
        present(sheet, animated: true)
    }
}

/// The reply menu's Show / Hide Steps for the menus stream (`1x-menus.md` §9): nil when the reply has none.
enum StepsMenu {
    static func item(forMessage messageId: String, in chat: ChatViewController) -> UIAction? {
        chat.activity.stepsMenuItem(forMessage: messageId)
    }
}

/// A cell's long-press menu takes extra items from the screen (Show / Hide Steps until the menus stream lands).
@MainActor protocol ChatCellMenuExtending: AnyObject {
    func chatCellMenuItems(rowId: String) -> [UIMenuElement]
}
