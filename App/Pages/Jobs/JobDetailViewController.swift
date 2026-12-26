// A job's page (docs/spec/1x-pages.md §3.5): the title and status, Run Now and Pause/Resume as glass tiles (on the Mac
// push buttons beside the title), the
// last error (folded), Schedule, Delivery, the prompt (6 lines, Show All), Run History (a session run opens its chat on
// this stack, a script run its output document read-only) and Delete Job. The title moves into the bar once the
// header scrolls under it. A job that disappears pops the page with "Job Removed".

import SwiftUI
import UIKit

@MainActor @Observable
final class JobDetailModel {
    let jobKey: String
    let store: JobsStore
    @ObservationIgnored let actions: JobActions
    @ObservationIgnored weak var controller: UIViewController?
    @ObservationIgnored weak var services: PagesServices?
    @ObservationIgnored let makeChat: (any ChatSessionModel) -> UIViewController
    var runs: [CronRun] = []
    var runsLoaded = false
    var runsFailed = false
    var errorOpen = false
    var promptOpen = false
    var cloning = false
    var cloneError: String?
    var clonedTitle: String?
    /// The last job seen (kept to draw while the store refreshes).
    var lastJob: CronJob?

    init(jobKey: String, store: JobsStore, actions: JobActions, services: PagesServices,
         makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.jobKey = jobKey
        self.store = store
        self.actions = actions
        self.services = services
        self.makeChat = makeChat
        lastJob = store.job(key: jobKey)
    }

    /// The gateway said the job is gone: the page shows Job Removed (when it can't pop, another page over it), not
    /// the copy it opened with.
    var removed = false

    var job: CronJob? {
        if removed { return nil }
        if let job = store.job(key: jobKey) { return job }
        return lastJob
    }

    /// The job left a list read that would show it (its bot's, or every bot's): gone, or only not listed this once.
    var leftTheList: Bool {
        guard !removed, let lastJob, store.hasList, store.job(key: jobKey) == nil, !store.deletedHere.contains(jobKey) else { return false }
        return store.scope == PagesScope.all || store.scope == lastJob.owner
    }

    /// [jobs] The `last_run_at` the newest runs read started with, and who to tell when it moves.
    @ObservationIgnored var runsReadFor: String??
    @ObservationIgnored var onLastRunChanged: (() -> Void)?

    func lastRunChanged() {
        guard let job else { return }
        if case .some(let seen) = runsReadFor, seen == job.lastRunAt { return }
        onLastRunChanged?()
    }

    func loadRuns() async {
        guard let job else { return }
        runsReadFor = .some(job.lastRunAt)
        do {
            runs = try await store.loadRuns(job)
            runsFailed = false
        } catch {
            runsFailed = true
        }
        runsLoaded = true
    }

    func run() { if let job, let controller { actions.runNow(job, from: controller) } }
    func togglePause() { if let job, let controller { actions.togglePause(job, from: controller) } }
    func delete() { if let job, let controller { actions.delete(job, from: controller, style: .alert) } }
    /// [jobs] Edit Job (the bar's Edit and the failed-run card, docs/spec/3x-jobs.md §6.3).
    func edit() { if let job, let controller { actions.edit(job, from: controller) } }

    func agentName(_ job: CronJob) -> String {
        services?.bots.first { $0.id == job.owner }?.name ?? job.profileName ?? job.owner
    }

    func showResult(_ run: CronRun) {
        guard UIDevice.current.userInterfaceIdiom == .phone, !isOpenClaw, run.opens == .chat, !run.isActive,
              let job, let navigation = controller?.navigationController else { open(run); return }
        guard navigation.topViewController === controller else { return }
        let page = UIHostingController(rootView: InkBotScaledRoot(JobRunResult(model: self, job: job, run: run)))
        page.navigationItem.title = String(localized: "Task Result")
        page.navigationItem.largeTitleDisplayMode = .never
        navigation.pushViewController(page, animated: true)
    }

    func open(_ run: CronRun) {
        guard let job, let controller, let navigation = controller.navigationController, let services,
              services.account?.id == store.account.id, services.gateway === store.client else { return }
        if services.account?.isOpenClaw == true, let client = services.gateway {
            openOpenClawRunTranscript(run, job: job, client: client, from: navigation.topViewController ?? controller)
            return
        }
        switch run.opens {
        case .chat:
            let session = SessionSummary(id: run.id, profile: run.profile ?? job.owner, title: store.title(job), preview: nil,
                                         lastActive: run.lastActive.map { Date(timeIntervalSince1970: $0) }, source: "cron",
                                         unread: false, isRunning: run.isActive)
            Haptics.play(.soft)
            let chat = makeChat(services.chat(for: session))
            chat.navigationItem.largeTitleDisplayMode = .never
            ChatViewController.push(chat, on: navigation) {}
        case .document(let stem):
            guard let home = job.hermesHome, !home.isEmpty, let client = services.gateway else { return }
            let jobDir = String(job.id)
            let path = "\(home.hasSuffix("/") ? String(home.dropLast()) : home)/cron/output/\(jobDir)/\(stem).md"
            let label = JobWords.cronRunLabel(run).title
            let owner = job.owner
            if InkFilePage.enabled, let account = services.account {
                let record = ArtifactRecord(id: path, kind: .file, value: path, href: path, label: "\(stem).md", sessionId: "",
                                            profile: owner, sessionTitle: label, timestamp: 0)
                let page = InkFilePage(name: record.label, origin: store.title(job)) {
                    let data = try await ArtifactFiles.download(client, path: path, profile: owner)
                    try Task.checkCancellation()
                    let url = ArtifactFiles.previewURL(account: account, record: record)
                    try await ArtifactFiles.save(data, to: url)
                    return url
                }
                page.reader = { url in
                    ArtifactTextViewController(title: label, markdown: true, language: nil) {
                        try await Task.detached { ArtifactFiles.runDocumentFirst(try String(contentsOf: url, encoding: .utf8)) }.value
                    }
                }
                page.measure(ChatWorkspace(client: client, profile: owner), path: path)
                page.valid = { [weak services] in services?.account?.id == account.id }
                page.show(from: navigation.topViewController ?? controller)
                return
            }
            let viewer = ArtifactTextViewController(title: label, backTitle: store.title(job), markdown: true, language: nil) {
                let data = try await ArtifactFiles.download(client, path: path, profile: owner)
                guard let text = String(data: data, encoding: .utf8) else { throw PagesMessageError(String(localized: "This file isn’t plain text.")) }
                return ArtifactFiles.runDocumentFirst(text)
            }
            // A document that can't be read here (not missing) opens in Quick Look instead (§5.6).
            if let account = services.account {
                let record = ArtifactRecord(id: path, kind: .file, value: path, href: path, label: "\(stem).md", sessionId: "",
                                            profile: owner, sessionTitle: label, timestamp: 0)
                viewer.openInQuickLook = { [weak viewer] in
                    guard let viewer else { return }
                    QuickLookPresenter.open(from: viewer) {
                        let data = try await ArtifactFiles.download(client, path: path, profile: owner)
                        let url = ArtifactFiles.previewURL(account: account, record: record)
                        try await ArtifactFiles.save(data, to: url)
                        return url
                    }
                }
            }
            // Back reads the job's name (the page's own title is empty until its header scrolls under the bar).
            controller.navigationItem.backButtonTitle = store.title(job)
            navigation.pushViewController(viewer, animated: true)
        case .nothing:
            break
        }
    }
}

final class JobDetailViewController: UIHostingController<InkBotScaledRoot<JobDetailView>> {
    let jobKey: String
    private let model: JobDetailModel
    private var refreshTask: Task<Void, Never>?
    private var observing = false
    // [jobs] Edit, and the run history's extra reads (docs/spec/3x-jobs.md §6.4).
    private lazy var editItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: String(localized: "Edit"), primaryAction: UIAction { [weak self] _ in self?.model.edit() })
        item.accessibilityIdentifier = "job.edit"
        return item
    }()
    private var sceneObservers: [NSObjectProtocol] = []
    private var seenChangeTick = 0
    private var changeTask: Task<Void, Never>?
    private var changeAgain = false
    private var watchingList = false
    private var watchingRun = false

    init(jobKey: String, store: JobsStore, actions: JobActions, services: PagesServices,
         makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.jobKey = jobKey
        model = JobDetailModel(jobKey: jobKey, store: store, actions: actions, services: services, makeChat: makeChat)
        super.init(rootView: InkBotScaledRoot(JobDetailView(model: model, titleUnderBar: { _ in })))
        model.controller = self
        rootView = InkBotScaledRoot(JobDetailView(model: model) { [weak self] under in
            guard let self else { return }
            let title = under ? (self.model.job.map(self.model.store.title) ?? "") :
                (UIDevice.current.userInterfaceIdiom == .phone ? String(localized: "Task Details") : "")
            if self.navigationItem.title != title { self.navigationItem.title = title }
        })
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = UIDevice.current.userInterfaceIdiom == .phone ? String(localized: "Task Details") : ""
        // [openclaw-look] jobs-2: on an OpenClaw gateway a phone's bar holds Run now (the round play button) and a "…"
        // menu with Edit, Clone, Pause, the scratchpad, the scheduler and Delete; the Mac's buttons stand in the head.
        if model.isOpenClaw {
            OCLookBar.mark(navigationItem)   // [openclaw-look] the page-coloured bar with round buttons
            navigationItem.rightBarButtonItems = DeviceWord.isMac ? [] : [moreItem, runItem]
        } else {
            navigationItem.rightBarButtonItem = model.actions.canEdit ? editItem : nil
        }
    }

    private lazy var runItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "play.fill"), primaryAction: UIAction { [weak self] _ in self?.model.run() })
        item.accessibilityLabel = String(localized: "Run now")
        item.accessibilityIdentifier = "job.run"
        return item
    }()

    private lazy var moreItem: UIBarButtonItem = {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done(self?.moreActions() ?? [])
        }])
        let item = UIBarButtonItem(image: InkGlyph.barImage("ellipsis"), menu: menu)
        item.accessibilityLabel = String(localized: "More")
        item.accessibilityIdentifier = "job.more"
        return item
    }()

    /// The "…" menu's actions, built when it opens so Pause or Resume and the enabled states are current.
    private func moreActions() -> [UIMenuElement] {
        guard let job = model.job else { return [] }
        let store = model.store
        let busy = store.isBusy(job)
        let paused = JobActions.isPaused(job)
        let edit = UIAction(title: String(localized: "Edit"), image: UIImage(systemName: "pencil")) { [weak self] _ in self?.model.edit() }
        if model.isOpenClawReadOnly { edit.attributes = .disabled }
        var main: [UIMenuElement] = [edit]
        if !model.isOpenClawReadOnly {
            main.append(UIAction(title: model.cloning ? String(localized: "Cloning…") : String(localized: "Clone Job"), image: UIImage(systemName: "doc.on.doc"),
                                 attributes: model.cloning ? .disabled : []) { [weak self] _ in
                guard let model = self?.model else { return }
                Task { await model.cloneOpenClawJob() }
            })
        }
        let pause = UIAction(title: paused ? String(localized: "Resume") : String(localized: "Pause"), image: UIImage(systemName: paused ? "play.circle" : "pause")) { [weak self] _ in
            self?.model.togglePause()
        }
        if busy || model.isOpenClawReadOnly { pause.attributes = .disabled }
        main.append(pause)
        let sheets: [UIMenuElement] = [
            UIAction(title: String(localized: "Job Scratchpad…"), image: UIImage(systemName: "note.text")) { [weak self] _ in self?.model.openOpenClawScratchpad() },
            UIAction(title: String(localized: "Scheduler Status & All Runs…"), image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
                self?.model.openOpenClawAllRuns()
            },
        ]
        let delete = UIAction(title: String(localized: "Delete Job"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.model.delete()
        }
        if model.isOpenClawReadOnly { delete.attributes.insert(.disabled) }
        return [UIMenu(options: .displayInline, children: main), UIMenu(options: .displayInline, children: sheets),
                UIMenu(options: .displayInline, children: [delete])]
    }

    /// The bar's Run now follows the job: off while a run is out or the job is busy (as the tiles were).
    private func observeRunState() {
        watchingRun = true
        withObservationTracking {
            if let job = model.job {
                runItem.isEnabled = !(model.isOpenClawReadOnly || model.store.isBusy(job) || model.store.showsRunning(job) || JobWords.runIsOut(job))
            } else {
                runItem.isEnabled = false
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.observing else { self.watchingRun = false; return }
                self.observeRunState()
            }
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = InkBotPalette.groupedPage
        view.accessibilityIdentifier = "job.detail"
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !observing { observing = true; model.store.noteAppear() }
        if !model.isOpenClaw {
            navigationItem.rightBarButtonItem = model.actions.canEdit ? editItem : nil
        }
        if model.isOpenClaw && !DeviceWord.isMac && !watchingRun { observeRunState() }
        startRefreshing()
        watchChanges()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if observing { observing = false; model.store.noteDisappear() }
        refreshTask?.cancel()
        refreshTask = nil
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        sceneObservers = []
        changeTask?.cancel()
        changeTask = nil
        changeAgain = false
    }

    /// [jobs] The run history is read again when the gateway says a job changed and when the app comes back to the
    /// front; nothing is read while the app is in the background or the page is not showing. Every read goes through
    /// `JobsStore.loadRuns` (`SharedReads`), so triggers that land together make one request.
    private func watchChanges() {
        seenChangeTick = model.store.detailRevision(model.jobKey)
        model.onLastRunChanged = { [weak self] in
            guard let self, self.observing, self.refreshTask != nil else { return }
            self.readAfterChange()
        }
        observeChangeTick()
        if !watchingList { observeList() }
        guard sceneObservers.isEmpty else { return }
        let center = NotificationCenter.default
        sceneObservers = [
            center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshTask?.cancel()
                    self?.refreshTask = nil
                    self?.changeTask?.cancel()
                    self?.changeTask = nil
                }
            },
            center.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.observing else { return }
                    self.startRefreshing()
                }
            },
        ]
    }

    /// Audit 863 (08c-11): a job that a list read no longer has (deleted elsewhere) is asked after at once, not at the
    /// next 60 s check; gone, the page pops with "Job Removed".
    private func observeList() {
        watchingList = true
        withObservationTracking {
            _ = model.store.listReads
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard self.observing else { self.watchingList = false; return }
                if self.model.leftTheList, let job = self.model.lastJob {
                    if case .some(.none) = await self.model.store.reload(job) { self.jobRemoved() }
                }
                if self.observing { self.observeList() } else { self.watchingList = false }
            }
        }
    }

    private func observeChangeTick() {
        withObservationTracking {
            _ = model.store.detailRevision(model.jobKey)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.observing else { return }
                let tick = self.model.store.detailRevision(self.model.jobKey)
                if tick != self.seenChangeTick, self.refreshTask != nil {
                    self.seenChangeTick = tick
                    self.readAfterChange()
                }
                self.observeChangeTick()
            }
        }
    }

    /// One read per burst of change events: the job first (so a new `last_run_at` lands with this read, not after
    /// it), then its runs. Events that arrive meanwhile make one more round, never one each.
    private func readAfterChange() {
        if changeTask != nil {
            // A write can land after the job GET began. Keep one trailing pass.
            changeAgain = true
            return
        }
        changeTask = Task { [weak self] in
            repeat {
                guard let self, self.observing, self.refreshTask != nil, let job = self.model.job else { break }
                try? await Task.sleep(for: .milliseconds(150))
                if Task.isCancelled { break }
                self.changeAgain = false
                if case .some(.none) = await self.model.store.reload(job) { break }
                guard !Task.isCancelled else { break }
                await self.model.loadRuns()
            } while self?.changeAgain == true && !Task.isCancelled
            if !Task.isCancelled { self?.changeTask = nil }
        }
    }

    /// Runs on open, then every 60 s (8 s without change events) while shown; the job itself again each time. A job
    /// the gateway no longer has pops the page.
    private func startRefreshing() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let job = self.model.job {
                    if case .some(.none) = await self.model.store.reload(job) {
                        self.jobRemoved()
                        return
                    }
                    guard !Task.isCancelled else { return }
                    await self.model.loadRuns()
                }
                // Recheck delivery while waiting: a stream that went silent should not
                // retain the entire healthy-stream delay. No network work on healthy ticks.
                let deadline = ContinuousClock.now + .seconds(60)
                repeat {
                    let remaining = ContinuousClock.now.duration(to: deadline)
                    guard remaining > .zero else { break }
                    await PowerPolls.wait(min(.seconds(8), remaining), floor: .zero)
                } while !Task.isCancelled && self.model.store.eventsHealthy
            }
        }
    }

    private func jobRemoved() {
        model.removed = true
        guard let navigation = navigationController, navigation.topViewController === self else { return }
        // [m9/ipad] In two panes this page is the right pane's first screen: the pane empties instead of a pop.
        let root = MainTabController.current
        let host: UIViewController? = root?.split ?? navigation.viewControllers.first
        if let root { root.leave(self, animated: true) } else { navigation.popViewController(animated: true) }
        if let host, host !== self { PagesHUD.show(String(localized: "Job Removed"), symbol: "trash", from: host) }
    }
}

struct JobDetailView: View {
    @Bindable var model: JobDetailModel
    var titleUnderBar: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let job = model.job {
                // [openclaw-look] An OpenClaw gateway's job is the web's job page (jobs-2), drawn once for both looks.
                if model.isOpenClaw {
                    OpenClawJobPage(model: model, job: job, titleUnderBar: titleUnderBar)
                } else {
                    content(job)
                }
            } else {
                InkBotEmptyStateView(symbol: "trash", title: String(localized: "Job Removed"), text: String(localized: "This job is no longer on your gateway."), placement: .page)
            }
        }
    }

    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private func phoneHeading(_ job: CronJob, title: String) -> some View {
        let icon = ScheduleIcon.resolve(job)
        return VStack(spacing: dp(8)) {
            ScheduleMark(icon: icon, size: 60)
            Text(icon.title(title))
                .font(Font.inkBot(.title2, weight: .bold))
                .foregroundStyle(Color.inkBotLabel)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("job.title")
                .onScrollVisibilityChange(threshold: 0.2) { visible in titleUnderBar(!visible) }
            TimelineView(.everyMinute) { tick in
                let status = scheduleStatus(job, now: tick.date)
                Text([model.agentName(job), status].joined(separator: " · "))
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    .accessibilityIdentifier("job.status")
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, dp(6))
    }

    private func scheduleStatus(_ job: CronJob, now: Date) -> String {
        let attention = model.store.attention(job, now: now)
        if attention.section == .completed { return String(localized: "Ended Tasks") }
        if attention.section == .paused { return String(localized: "Paused") }
        if model.store.showsRunning(job) || attention.section == .running { return String(localized: "Running") }
        if let next = PagesDate.parse(job.nextRunAt) {
            if attention.overdue != nil { return String(localized: "Overdue") + " · " + JobWords.relativeDateTime(next, now: now) }
            return JobWords.edgeDay(next, now, calendar: .current) + " " + next.formatted(date: .omitted, time: .shortened)
        }
        return JobWords.statusWord(job, now: now)
    }

    private func phoneActions(_ job: CronJob, busy: Bool, paused: Bool) -> some View {
        let running = model.store.showsRunning(job) || JobWords.runIsOut(job)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: dp(10))) : AnyLayout(HStackLayout(spacing: dp(10)))
        return layout {
            Button { model.run() } label: {
                HStack {
                    if running { ProgressView().controlSize(.small) } else { Image(systemName: "play") }
                    Text(running ? "Running" : "Run Now")
                }.frame(maxWidth: .infinity, minHeight: dp(32))
            }
            .inkBotProminentButtonStyle()
            .disabled(busy || running)
            .accessibilityIdentifier("job.run")
            if JobWords.jobState(job) != "completed" {
                Button { model.togglePause() } label: {
                    HStack {
                        if busy && !running { ProgressView().controlSize(.small) }
                        else { Image(systemName: paused ? "play" : "pause") }
                        Text(paused ? "Resume" : "Pause")
                    }.frame(maxWidth: .infinity, minHeight: dp(32))
                }
                .inkBotBorderedButtonStyle()
                .disabled(busy)
                .accessibilityIdentifier("job.pause")
            }
        }
        .font(Font.inkBot(.subheadline, weight: .semibold))
        .buttonBorderShape(.capsule)
    }

    private func fact(_ symbol: String, label: String, value: String) -> some View {
        HStack(spacing: dp(12)) {
            Image(systemName: symbol).frame(width: dp(22)).foregroundStyle(Color.inkBotLabel2)
            Text(value).foregroundStyle(Color.inkBotLabel)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func phoneFacts(_ job: CronJob) -> some View {
        Section {
            let schedule = JobWords.scheduleWords(job)
            if !schedule.isEmpty && schedule != "—" {
                fact("clock", label: String(localized: "Schedule Time"), value: schedule)
            }
            let delivery = JobWords.humanDeliver(job.deliver ?? "", origin: job.origin,
                labels: JobDelivery.labels, names: JobWords.knownChatNames(model.store.jobs))
            fact("paperplane", label: String(localized: "Delivers To"), value: delivery)
                .accessibilityIdentifier("job.delivers")
            if let name = job.model, !name.isEmpty {
                fact("cpu", label: String(localized: "Model"), value: ModelNames.displayModelName(name, provider: job.provider ?? ""))
            }
            let text = JobWords.jobDescription(job)
            if !text.isEmpty {
                let script = JobWords.jobIsScriptOnly(job) && (job.prompt ?? "").isEmpty
                HStack(alignment: .top, spacing: dp(12)) {
                    Image(systemName: script ? "terminal" : "text.alignleft")
                        .frame(width: dp(22)).padding(.top, dp(6)).foregroundStyle(Color.inkBotLabel2)
                        .accessibilityLabel(script ? "Script" : "Task Instructions")
                    PromptBlock(text: script ? text : PagesMarkdown.promptMarkdown(text), markdown: !script, open: $model.promptOpen)
                }
            }
        }
    }

    private func content(_ job: CronJob) -> some View {
        let store = model.store
        let title = store.title(job)
        let busy = store.isBusy(job)
        let paused = JobActions.isPaused(job)
        let state = JobWords.jobState(job)
        return List {
            Section {
                // [desktoplook] The title, tiles and error card stand on the page: no outline round them (it boxed the
                // title with the tiles and cut the tiles' sides, owner 2026-10-30).
                Group {
                    if phone { phoneHeading(job, title: title) }
                    else { header(job, title: title, busy: busy, paused: paused) }
                }
                    .inkBotDesktopBareRow()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    // [Mac AAA 2026-11-16] On the Mac the name starts on the page's one edge, where "Schedule", "Repeats"
                    // and "Run History" do (it stood 16 pt left of them, 4 pt inside the cards' edge).
                    // Mac calls Q6: the push buttons end as far in as the name starts (on the rows' words' edge).
                    .listRowInsets(EdgeInsets(top: 0, leading: DeviceWord.isMac ? dp(20) : 4, bottom: dp(6), trailing: DeviceWord.isMac ? dp(20) : 4))
                // Owner 2026-11-17 (Mac calls Q6): on the Mac Run Now and Pause are push buttons beside the name
                // (`header`); the iPhone and iPad keep the two tiles.
                if !DeviceWord.isMac && model.actions.canEdit {
                    Group {
                        if phone { phoneActions(job, busy: busy, paused: paused) }
                        else { tiles(job, busy: busy, paused: paused) }
                    }
                        .inkBotDesktopBareRow()
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: dp(6), leading: 0, bottom: dp(6), trailing: 0))
                }
                if let error = job.lastError, !error.isEmpty {
                    errorCard(error, busy: busy)
                        .inkBotDesktopBareRow()
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: dp(6), leading: 0, bottom: dp(6), trailing: 0))
                }
                let attention = store.attention(job)
                if let failure = attention.failure, !store.showsRunning(job) {
                    Button {
                        model.actions.setFailuresDismissed(!attention.dismissed, for: [failure])
                    } label: {
                        Label(attention.failureActionTitle, systemImage: attention.failureActionSymbol)
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: dp(44))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("job.failure.dismiss")
                    .inkBotDesktopBareRow()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                }
            }
            .listSectionSeparator(.hidden)

            if phone {
                phoneFacts(job)
            } else {
                scheduleSections(job, state: state, paused: paused)
            }

            JobRunHistory(model: model, job: job)

            if !phone && model.actions.canEdit {
                Section {
                    Button(role: .destructive) { model.delete() } label: {
                        Text("Delete Job").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("job.delete")
                }
                .padding(.top, dp(8))
            }
        }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
        .inkBotMacReadableColumn()   // [mac-ten] the readable column, not the iPhone's page stretched across the pane
        // The title starts just under the bar (owner 2026-10-10: headers sat too low), not under a first-section gap.
        .contentMargins(.top, 8, for: .scrollContent)
        .listSectionSpacing(16)
        .refreshable {
            _ = await store.reload(job)
            await model.loadRuns()
        }
        .onChange(of: job.lastRunAt) { model.lastRunChanged() }
    }

    @ViewBuilder private func scheduleSections(_ job: CronJob, state: String, paused: Bool) -> some View {
        let store = model.store
        Section {
            LabeledContent("Repeats", value: JobWords.scheduleWords(job))
            // Verify round 3: only when there is a next run (or a pause) to say: an active job without
            // `next_run_at` drew an empty row (a List gives even an empty TimelineView a row).
            if state != "completed" && state != "disabled" && (paused || !(job.nextRunAt ?? "").isEmpty) {
                TimelineView(.everyMinute) { context in
                    if paused {
                        LabeledContent("Next Run", value: String(localized: "Paused"))
                    } else if JobWords.nextRunOverdue(job, now: context.date) != nil {
                        LabeledContent("Overdue Since", value: JobWords.relativeDateTime(job.nextRunAt, now: context.date))
                    } else if let next = job.nextRunAt, !next.isEmpty {
                        LabeledContent("Next Run", value: JobWords.relativeDateTime(next, now: context.date))
                    }
                }
            }
            if let last = job.lastRunAt, !last.isEmpty {
                let failed = JobWords.hasFailedResult(job)
                LabeledContent("Last Run", value: String(localized: "\(JobWords.relativeDateTime(last)) · \(failed ? String(localized: "Failed") : String(localized: "Succeeded"))"))
            }
        } header: { InkBotSectionLabel { Text("Schedule") } }

        // UX study #90: no "Delivery" header over its one "Delivers To" row; the model, not a schedule fact, sits
        // with it.
        Section {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text("Delivers To").foregroundStyle(Color.inkBotLabel)
                // [jobs] D-J8: the same words as the editor's row ("Run History Only").
                Text(JobWords.humanDeliver(job.deliver ?? "", origin: job.origin, labels: JobDelivery.labels,
                                           names: JobWords.knownChatNames(store.jobs)))
                    .accessibilityIdentifier("job.delivers")
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
            }
            .padding(.vertical, dp(4))
            if let model = job.model, !model.isEmpty {
                InkBotFormRow(value: ModelNames.displayModelName(model, provider: job.provider ?? "")) {
                    Text("Model").foregroundStyle(Color.inkBotLabel)
                }
                .accessibilityElement(children: .combine)
            }
        }

        promptSection(job)
    }

    private func header(_ job: CronJob, title: String, busy: Bool, paused: Bool) -> some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            HStack(alignment: .firstTextBaseline, spacing: dp(12)) {
                Text(title)
                    .font(DeviceWord.isMac ? Font.inkBot(.title3, weight: .semibold) : Font.inkBotSystem(.title, design: .default, weight: .bold))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("job.title")
                    .onScrollVisibilityChange(threshold: 0.2) { visible in titleUnderBar(!visible) }
                if DeviceWord.isMac { macButtons(job, busy: busy, paused: paused) }
            }
            let raw = JobWords.jobTitle(job)
            if raw != title {
                // Mac polish #68: a line of words in the second grey (`cardNote`), not the faintest (2.2:1 in the iOS look).
                Text(raw).font(Font.inkBot(.footnote)).foregroundStyle(Color(uiColor: InkBotPalette.cardNote)).textSelection(.enabled)
            }
            HStack(spacing: dp(8)) {
                let status = model.store.showsRunning(job) ? String(localized: "Running") : JobWords.statusWord(job)
                // [Mac full pass 2026-11-14] The red card under the buttons already says "Last run failed: …" with the
                // reason; the same words under the title said it twice. The line stays for every other state.
                let cardSaysIt = status == String(localized: "Last run failed") && !(job.lastError ?? "").isEmpty
                if !cardSaysIt {
                    Text(status)
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(status == String(localized: "Last run failed") ? Color.inkBotRed : status == String(localized: "Overdue") ? Color.inkBotOrange : Color.inkBotLabel2)
                        .accessibilityIdentifier("job.status")
                }
                if JobWords.jobIsScriptOnly(job) {
                    Text("Script")
                        .font(Font.inkBot(.caption, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                        .padding(.horizontal, dp(8)).padding(.vertical, dp(2))
                        .background(Capsule().fill(Color.inkBotFill3))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tiles(_ job: CronJob, busy: Bool, paused: Bool) -> some View {
        // `runOut`: the busy work is a Run Now; `running` also covers a run the gateway has out, or a bot still on its output.
        let runOut = model.store.showsRunning(job)
        let running = runOut || JobWords.isRunning(job)
        return HStack(spacing: dp(12)) {
            Button { model.run() } label: {
                tileLabel(title: String(localized: "Run Now"), symbol: "bolt", spinning: running)
            }
            .inkBotGlassButtonStyle()
            .buttonBorderShape(.roundedRectangle(radius: 18))
            // Audit 863 (08c-7): a run already out can't be run again (it ended in "already running"); a bot still on
            // the last run's output can.
            .disabled(busy || runOut || JobWords.runIsOut(job))
            .accessibilityIdentifier("job.run")
            Button { model.togglePause() } label: {
                tileLabel(title: paused ? String(localized: "Resume") : String(localized: "Pause"), symbol: paused ? "play" : "pause", spinning: busy && !runOut)
            }
            .inkBotGlassButtonStyle()
            .buttonBorderShape(.roundedRectangle(radius: 18))
            .disabled(busy)
            .accessibilityIdentifier("job.pause")
        }
    }

    /// Owner 2026-11-17 (Mac calls Q6): Run Now and Pause (Resume) as the Mac's push buttons (`MacPushButtonStyle`, as
    /// Status & Maintenance's Run), beside the job's name; the same names, states and spinners as the iPhone's tiles.
    private func macButtons(_ job: CronJob, busy: Bool, paused: Bool) -> some View {
        let runOut = model.store.showsRunning(job)
        let running = runOut || JobWords.isRunning(job)
        return HStack(spacing: dp(8)) {
            Button { model.run() } label: { macLabel(String(localized: "Run Now"), spinning: running) }
                .inkBotMacBordered()
                .fixedSize()
                .disabled(busy || runOut || JobWords.runIsOut(job))   // Audit 863 (08c-7), as the tile
                .help("Run Now")
                .accessibilityLabel(String(localized: "Run Now"))
                .accessibilityIdentifier("job.run")
            Button { model.togglePause() } label: { macLabel(paused ? String(localized: "Resume") : String(localized: "Pause"), spinning: busy && !runOut) }
                .inkBotMacBordered()
                .fixedSize()
                .disabled(busy)
                .help(paused ? "Resume" : "Pause")
                .accessibilityLabel(paused ? "Resume" : "Pause")
                .accessibilityIdentifier("job.pause")
        }
    }

    private func macLabel(_ title: String, spinning: Bool) -> some View {
        HStack(spacing: dp(6)) {
            if spinning { ProgressView().controlSize(.mini) }
            Text(title)
        }
    }

    private func tileLabel(title: String, symbol: String, spinning: Bool) -> some View {
        VStack(spacing: dp(4)) {
            // One slot the height of the tallest glyph (the bolt) for every icon and the spinner, so Run Now's and
            // Pause's words sit on one line (2026-10-30: the bolt pushed "Run Now" 2 pt below "Pause").
            Image(systemName: "bolt").inkBotSymbolFont(18, weight: .semibold, cap: 28).hidden()
                .overlay {
                    if spinning { ProgressView().controlSize(.small) }
                    else { Image(systemName: symbol).inkBotSymbolFont(18, weight: .semibold, cap: 28) }
                }
                .frame(minHeight: dp(20))
            Text(title).font(Font.inkBot(.footnote, weight: .semibold))
        }
        .frame(maxWidth: .infinity, minHeight: dp(48))
    }

    private func errorCard(_ error: String, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            Button {
                Haptics.play(.selection)   // a fold, as Jobs' Completed fold
                InkBotMotion.withAnimation(.snappy) { model.errorOpen.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("Last run failed: \(JobWords.lastErrorSummary(error))")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .rotationEffect(.degrees(model.errorOpen ? 180 : 0))
                }
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotRed)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("job.error")
            if model.errorOpen {
                Text(error)
                    .font(Font.inkBotSystem(.caption, design: .monospaced))
                    .foregroundStyle(Color.inkBotRed)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.actions.canEdit {
                // [jobs] Edit Job beside Run Again (docs/spec/3x-jobs.md §6.3); stacked at accessibility sizes.
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: dp(10))) : AnyLayout(HStackLayout(spacing: dp(10)))
                layout {
                    Button { model.edit() } label: {
                        Text("Edit Job").font(Font.inkBot(.subheadline, weight: .semibold)).frame(maxWidth: .infinity, minHeight: dp(28))
                    }
                    .inkBotBorderedButtonStyle()
                    .accessibilityIdentifier("job.error.edit")
                    Button { model.run() } label: {
                        Text("Run Again").font(Font.inkBot(.subheadline, weight: .semibold)).frame(maxWidth: .infinity, minHeight: dp(28))
                    }
                    .inkBotProminentButtonStyle()
                    .accessibilityIdentifier("job.error.run")
                }
                .tint(Color.inkBotRed)
                .disabled(busy)
            }
        }
        .padding(dp(14))
        .background(RoundedRectangle(cornerRadius: Theme.isDesktop ? DesktopRows.radius : 14, style: .continuous)
            .fill(Color.inkBotRed.opacity(0.1)))
    }

    @ViewBuilder
    private func promptSection(_ job: CronJob) -> some View {
        let text = JobWords.jobDescription(job)
        if !text.isEmpty {
            let scriptOnly = JobWords.jobIsScriptOnly(job) && (job.prompt ?? "").isEmpty
            Section {
                PromptBlock(text: scriptOnly ? text : PagesMarkdown.promptMarkdown(text), markdown: !scriptOnly, open: $model.promptOpen)
            } header: { InkBotSectionLabel { Text(scriptOnly ? "Script" : "Prompt") } }
        }
    }
}

/// The editor borrows the same run history, output viewers and confirmations as the read-only job page.
/// The editor owns its own navigation stack, so visiting a result never discards an unsaved change.
@MainActor
final class JobEditorResults {
    let detail: JobDetailModel
    private let model: JobEditorModel
    var controller: UIViewController? {
        get { detail.controller }
        set { detail.controller = newValue }
    }

    init(model: JobEditorModel, actions: JobActions, services: PagesServices,
         makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        self.model = model
        detail = JobDetailModel(jobKey: model.job?.key ?? "", store: model.store, actions: actions,
                                services: services, makeChat: makeChat)
        if detail.lastJob == nil { detail.lastJob = model.job }
    }

    private var running: Bool {
        guard let job = detail.job else { return false }
        return detail.store.showsRunning(job) || JobWords.isRunning(job) || detail.runs.first?.isActive == true
    }

    var lastRun: String {
        guard let job = detail.job else { return String(localized: "Job Removed") }
        if running { return String(localized: "Running") }
        if let note = JobWords.lastRunNote(job) { return note }
        if JobWords.hasFailedResult(job) { return String(localized: "Last run failed") }
        if let run = detail.runs.first { return JobWords.cronRunLabel(run).title }
        if !detail.runsLoaded { return String(localized: "Loading runs…") }
        return detail.runsFailed ? String(localized: "Couldn’t load the run history.") : String(localized: "No saved runs yet")
    }

    var failure: String? {
        guard !running, let error = detail.job?.lastError, !error.pgTrim.isEmpty else { return nil }
        return JobWords.lastErrorSummary(error)
    }

    enum Action: Equatable {
        case run, progress, failure, chat, result
    }

    /// Never send someone to a previous successful run while a newer one is still running or has failed.
    var action: Action? {
        guard let job = detail.job, !detail.store.deletedHere.contains(job.key) else { return nil }
        if running { return .progress }
        if JobWords.hasFailedResult(job) { return .failure }
        guard detail.runsLoaded, !detail.runsFailed else { return nil }
        guard let latest = detail.runs.first else {
            guard detail.actions.canEdit, job.lastRunAt == nil, (job.lastStatus ?? "").pgTrim.isEmpty else { return nil }
            return .run
        }
        if detail.isOpenClaw { return .result }
        switch latest.opens {
        case .chat: return .chat
        case .document: return (job.hermesHome ?? "").isEmpty ? nil : .result
        case .nothing: return nil
        }
    }

    var actionTitle: String? {
        switch action {
        case .run: String(localized: "Run Now")
        case .progress: String(localized: "View Progress")
        case .failure: String(localized: "View Failure")
        case .chat: String(localized: "Open Chat")
        case .result: String(localized: "View Result")
        case nil: nil
        }
    }

    var actionEnabled: Bool {
        guard let job = detail.job, let action, !model.saving else { return false }
        return action != .run || (!model.isDirty && !detail.store.isBusy(job))
    }

    func performAction() {
        guard actionEnabled else { return }
        switch action {
        case .run: detail.run()
        case .progress:
            if let latest = detail.runs.first, latest.isActive, latest.opens == .chat { detail.open(latest) }
            else { showHistory() }
        case .failure: showHistory()
        case .chat, .result:
            if let latest = detail.runs.first { detail.open(latest) }
        case nil: break
        }
    }

    func showHistory() {
        guard let controller, let navigation = controller.navigationController,
              navigation.topViewController === controller, !model.saving else { return }
        controller.view.endEditing(true)
        let page = SettingsPageController(title: String(localized: "Run History"), JobEditorHistory(results: self))
        page.view.accessibilityIdentifier = "job.editor.history.page"
        navigation.pushViewController(page, animated: true)
    }

    /// SharedReads coalesces concurrent reads while pushing the history page. Store events and the end
    /// of a manual run are both significant, including a run that didn't retain any output.
    func observe() async {
        let store = detail.store
        store.noteAppear()
        defer { store.noteDisappear() }
        let changes = Observations {
            (store.detailRevision(self.detail.jobKey), self.detail.job?.lastRunAt,
             self.detail.job.map { store.showsRunning($0) || JobWords.isRunning($0) })
        }
        var previous: (Int, String?, Bool?)?
        for await change in changes {
            guard !Task.isCancelled else { break }
            if let previous, previous == change { continue }
            previous = change
            await detail.loadRuns()
        }
    }
}

private struct JobEditorHistory: View {
    let results: JobEditorResults
    private var detail: JobDetailModel { results.detail }

    var body: some View {
        Group {
            if let job = detail.job {
                if detail.isOpenClaw {
                    OpenClawJobPage(model: detail, job: job, titleUnderBar: { _ in }, historyOnly: true)
                } else {
                    List {
                        if JobWords.isRunning(job) || detail.store.showsRunning(job) || detail.runs.first?.isActive == true {
                            Label("Running", systemImage: "clock")
                        }
                        if JobWords.hasFailedResult(job) {
                            Section {
                                Label("Last run failed", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(Color.inkBotRed)
                                if let error = job.lastError, !error.pgTrim.isEmpty {
                                    Text(error).textSelection(.enabled)
                                }
                                let attention = detail.store.attention(job)
                                if let failure = attention.failure {
                                    Button(attention.failureActionTitle) {
                                        detail.actions.setFailuresDismissed(!attention.dismissed, for: [failure])
                                    }
                                }
                            }
                        }
                        JobRunHistory(model: detail, job: job)
                    }
                    .inkBotGroupedPage()
                    .refreshable {
                        _ = await detail.store.reload(job)
                        await detail.loadRuns()
                    }
                }
            }
        }
        .task { await results.observe() }
    }
}

private struct JobRunResult: View {
    let model: JobDetailModel
    let job: CronJob
    let run: CronRun
    @State private var output: String?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(14)) {
                Text([model.agentName(job), JobWords.runTime(run)].joined(separator: " · "))
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotTintText)
                Text(model.store.title(job))
                    .font(Font.inkBot(.title2, weight: .bold)).accessibilityAddTraits(.isHeader)
                if failed {
                    Text("Couldn’t load the run result.").foregroundStyle(Color.inkBotLabel2)
                    Button("Try Again") { attempt += 1 }
                } else if let output {
                    if output.isEmpty {
                        Text("No text result saved.").foregroundStyle(Color.inkBotLabel2)
                    } else {
                        FoldedMarkdown(text: output, lines: 48)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(dp(20))
            .background(Color.inkBotGroupedCard, in: RoundedRectangle(cornerRadius: dp(20), style: .continuous))
            .padding(.horizontal, dp(16))
            .padding(.top, dp(8))
        }
        .background(Color.inkBotGroupedPage.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            Button { model.open(run) } label: {
                Label("Back to Chat", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: dp(32))
            }
            .inkBotProminentButtonStyle().buttonBorderShape(.capsule)
            .accessibilityIdentifier("job.result.chat")
            .padding(dp(16))
        }
        .task(id: attempt) {
            failed = false
            do {
                let answer = try await Self.read(run, client: model.store.client, owner: job.owner)
                try Task.checkCancellation()
                guard model.services?.gateway === model.store.client else { return }
                output = answer
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    /// Use the first turn of the run session. Later replies may be unrelated follow-up questions.
    @concurrent private static func read(_ run: CronRun, client: any GatewayClient, owner: String) async throws -> String {
        let request = HistoryRequest(storedSessionId: run.id, profile: run.profile ?? owner, limit: 100,
                                     order: "oldest", inlineImages: false)
        let (page, _) = try await HistoryAPI.fetch(client: client, request: request, features: nil)
        guard page.pagination?.order != "latest" || !page.possiblyTruncated else { return "" }
        let messages = InlineMediaStore.$accountId.withValue(client.account.id) { Hydration.fold(page.rows).messages }
        var answer = ""
        var started = false
        for message in messages {
            if message.role == .user {
                if started { break }
                started = true
            }
            guard message.role == .assistant else { continue }
            started = true
            let text = ReasoningTags.strip(ChatTranscript.blocks(message)).pgTrim
            if !text.isEmpty { answer = text }
        }
        return answer
    }
}

private extension JobWords {
    static func runTime(_ run: CronRun) -> String {
        guard let seconds = run.startedAt ?? run.lastActive else { return cronRunLabel(run).title }
        let date = Date(timeIntervalSince1970: seconds)
        return edgeDay(date, Date(), calendar: .current) + " " + date.formatted(date: .omitted, time: .shortened)
    }
}

private struct JobRunHistory: View {
    let model: JobDetailModel
    let job: CronJob

    var body: some View {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        let note = JobWords.lastRunNote(job)
        Section {
            if model.runsFailed && model.runsLoaded {
                Button {
                    model.runsLoaded = false
                    Task { await model.loadRuns() }
                } label: {
                    Label("Retry Loading History", systemImage: "arrow.clockwise")
                }.accessibilityIdentifier("job.history.retry")
            }
            if !model.runsLoaded {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, dp(6))
            } else if model.runs.isEmpty {
                // [mac] Stress test 2026-10-31: under "Last ran yesterday at 6:00 AM · Failed", "No saved runs yet" read as
                // the job never having run. It ran; Hermes kept nothing from it.
                Text(model.runsFailed ? "Couldn’t load the run history." : note == nil ? "No saved runs yet" : "No output saved from its runs")
                    .foregroundStyle(Color.inkBotLabel2)
            } else {
                ForEach(model.runs) { run in
                    let label = JobWords.cronRunLabel(run)
                    let opens = run.opens != .nothing && (run.opens == .chat || !(job.hermesHome ?? "").isEmpty)
                    let row = HStack(spacing: dp(8)) {
                        VStack(alignment: .leading, spacing: dp(2)) {
                            Text(phone ? JobWords.runTime(run) : label.title).foregroundStyle(Color.inkBotLabel)
                            if (!phone || run.source == "cron_output") && !label.detail.isEmpty {
                                Text(label.detail).font(Font.inkBot(.footnote))
                                    .foregroundStyle(label.detail.hasPrefix(String(localized: "Failed")) ? Color.inkBotRed : Color.inkBotLabel2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if phone && run.isActive {
                            ProgressView().controlSize(.small).accessibilityLabel("Task Running")
                        } else if phone, run.source != "cron_output", let start = run.startedAt,
                                  let last = PagesDate.parse(job.lastRunAt), abs(last.timeIntervalSince1970 - start) < 1 {
                            if JobWords.hasFailedResult(job) {
                                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.inkBotRed).accessibilityLabel("Failed")
                            } else if ["ok", "success", "completed", "succeeded"].contains(job.lastStatus?.lowercased() ?? "") {
                                Image(systemName: "checkmark").foregroundStyle(Color.inkBotTintText).accessibilityLabel("Succeeded")
                            }
                        }
                        if opens { SettingsChevron() }
                    }
                    .padding(.vertical, dp(6))
                    .contentShape(Rectangle())
                    // [Mac AAA 2026-11-16] A run with nothing to open is a plain row: as a disabled button its date and
                    // its red "Failed · …" were drawn dimmed, as if the run itself were switched off.
                    Group {
                        if opens {
                            Button { model.showResult(run) } label: { row }.buttonStyle(.plain)
                        } else {
                            row.accessibilityElement(children: .combine)
                        }
                    }
                    .accessibilityIdentifier("job.run-row.\(run.id)")
                }
            }
        } header: { InkBotSectionLabel {
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(phone || model.runs.isEmpty ? "Run History" : "Run History · \(model.runs.count)")
                if !phone, let note { Text(note).textCase(nil).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
                if phone, model.runs.isEmpty, let date = PagesDate.parse(job.lastRunAt) {
                    Text(JobWords.relativeDateTime(date)).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
            }
        } }
    }
}

/// A prompt or script: 6 lines, then Show All in place.
private struct PromptBlock: View {
    var text: String
    var markdown: Bool
    @Binding var open: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        let attributed = render()
        VStack(alignment: .leading, spacing: dp(8)) {
            AttributedTextView(text: attributed, maxLines: open ? 0 : 6, identifier: "job.prompt")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            if !open && AttributedTextView.exceeds(attributed, lines: 6, width: width) {
                Button("Show All") { Haptics.play(.selection); InkBotMotion.withAnimation(.snappy) { open = true } }
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.inkBotTint)
            }
        }
        .padding(.vertical, dp(4))
    }

    private func render() -> NSAttributedString {
        let category = UIContentSizeCategory(typeSize)
        if markdown { return PagesMarkdown.attributed(text, category: category) }
        let font = InkBotFont.mono(13, like: .footnote, category: category)
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: InkBotPalette.label])
    }
}

/// [Mac UI check 2026-11-13] ⌘R reads the job and its runs again, as the pull does (the Mac has no pull).
extension JobDetailViewController: KeyRefreshing {
    var keyRefresh: (() -> Void)? {
        { [weak self] in
            guard let model = self?.model, let job = model.job else { return }
            Task {
                _ = await model.store.reload(job)
                await model.loadRuns()
            }
        }
    }
}
