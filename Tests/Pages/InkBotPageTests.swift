import Testing
import UIKit
@testable import HermesHQNative

@MainActor private final class InkBotPageFixture: PagesServices {
    let client = PagesFakeClient()
    var account: GatewayAccount? { client.account }
    var gateway: (any GatewayClient)? { client }
    var bots: [Bot] { [] }
    var readOnlyGateway = true
    var onSignOutPages: (() -> Void)?
    func chat(for session: SessionSummary) -> ChatSessionModel { fatalError("Unexpected chat") }
}

@MainActor struct InkBotPageTests {
    @Test func scheduleCardSeparatesIconFromTitleWithoutDroppingText() {
        let explicit = JobRowView.cardTitle("📁  项目归档")
        #expect(explicit.icon == "📁")
        #expect(explicit.title == "项目归档")
        #expect(JobRowView.cardTitle("🗂️").title == "🗂️")
        #expect(JobRowView.cardTitle("每周健康简报").icon == "🩺")
        #expect(JobRowView.cardTitle("文件整理").icon == "🗂️")
        #expect(JobRowView.cardTitle("123").title == "123")
    }

    @Test func scheduledEditorOnlyOffersActionsWithMatchingResults() {
        let fixture = InkBotPageFixture()
        fixture.readOnlyGateway = false
        let store = JobsStore(client: fixture.client, account: fixture.client.account, directory: nil)
        var job = CronJob(id: "demo")
        let model = JobEditorModel(store: store, mode: .edit(job), bots: [], profile: job.owner)
        let results = JobEditorResults(model: model, actions: JobActions(store: store), services: fixture) { _ in UIViewController() }
        #expect(results.action == nil)
        results.detail.runsLoaded = true
        results.detail.runsFailed = true
        #expect(results.action == nil)
        results.detail.runsFailed = false
        #expect(results.action == .run && results.actionEnabled)
        model.form.prompt = "A pending change"
        #expect(!results.actionEnabled)
        store.readOnlyGateway = true
        #expect(results.action == nil)
        store.readOnlyGateway = false
        results.detail.runs = [CronRun(id: "demo-session")]
        #expect(results.action == .chat && results.actionEnabled)
        job.lastError = "No data"
        results.detail.lastJob = job
        #expect(results.action == .failure && results.failure == "No data")
        job.state = "running"
        results.detail.lastJob = job
        #expect(results.action == .progress && results.failure == nil)
        job.state = "scheduled"
        job.lastError = nil
        results.detail.lastJob = job
        var document = CronRun(id: "cron_output:demo:report")
        document.source = "cron_output"
        results.detail.runs = [document]
        #expect(results.action == nil)
        job.hermesHome = "/demo"
        results.detail.lastJob = job
        #expect(results.action == .result)
        document.id = "cron_output:demo:latest"
        results.detail.runs = [document]
        #expect(results.action == nil)
        #expect(fixture.client.log.isEmpty)
    }

    @Test func phoneTaskMenuOnlyIncludesAvailableAlternativeDestinations() {
        typealias Dashboard = InkBotTasksController
        #expect(Dashboard.menuSources([.jobs], phone: true).isEmpty)
        #expect(Dashboard.menuSources([.jobs, .board], phone: true) == [.board])
        #expect(Dashboard.menuSources(Dashboard.Source.allCases, phone: true) == [.todos, .board, .goals])
        #expect(Dashboard.menuSources([.todos, .jobs], phone: false) == [.todos, .jobs])
    }

    @Test func dashboardStatusKeepsFailuresVisibleAndSeparatesPausedAndCompleted() {
        typealias Status = InkBotTasksController.Status
        #expect(Status.forJob(.needsAttention) == .enabled)
        #expect(Status.forJob(.running) == .enabled)
        #expect(Status.forJob(.scheduled) == .enabled)
        #expect(Status.forJob(.paused) == .paused)
        #expect(Status.forJob(.completed) == .completed)
    }

    @Test func dashboardTracksOptionalSourcesInCompletedAndEnabledOnly() {
        typealias Status = InkBotTasksController.Status
        let idle: (Bool, String?) = (false, nil)
        for status in [Status.completed, .enabled] {
            #expect(status.loadState(jobs: idle, todos: (true, nil), board: idle).pending)
            #expect(status.loadState(jobs: idle, todos: idle, board: (true, nil)).pending)
            #expect(status.loadState(jobs: idle, todos: (false, "Forbidden"), board: idle).error == "Forbidden")
            #expect(status.loadState(jobs: idle, todos: (false, "Plugin not found"), board: (false, "Offline")).error == "Offline")
            #expect(status.loadState(jobs: idle, todos: idle, board: (false, "Plugin not found")).error == nil)
        }
        let paused = Status.paused.loadState(jobs: idle, todos: (true, nil), board: (false, "Offline"))
        #expect(!paused.pending && paused.error == nil)
        for status in Status.allCases {
            let cron = status.loadState(jobs: (true, "Plugin not found"), todos: (false, "Forbidden"), board: idle)
            #expect(cron.pending && cron.error == "Plugin not found")
        }
    }

    @Test func dashboardDistinguishesCompletedSchedulesFromSuccessfulRuns() {
        typealias Status = InkBotTasksController.Status
        var job = CronJob(id: "demo")
        job.lastStatus = "ok"
        #expect(Status.completed.recentJob(job, section: .scheduled) == nil)
        job.lastRunAt = "2026-11-20T11:00:00Z"
        for status in [Status.completed, .enabled] {
            #expect(status.recentJob(job, section: .scheduled)?.detail == String(localized: "Last run succeeded"))
        }
        #expect(Status.paused.recentJob(job, section: .paused) == nil)
        job.lastError = "Request timed out"
        #expect(Status.completed.recentJob(job, section: .needsAttention) == nil)
        #expect(Status.enabled.recentJob(job, section: .scheduled) == nil)
        job.state = "completed"
        job.lastError = nil
        job.lastStatus = "failed"
        #expect(Status.completed.recentJob(job, section: .completed)?.detail == String(localized: "Last run failed"))
    }

    @Test func recommendationsRotateWithoutDuplicatesAndRespectManualExpansion() {
        let templates = (0..<7).map { Blueprint(key: String($0), title: "Template \($0)") }
        var suggestions = InkBotTasksController.Suggestions()
        #expect(suggestions.rows.isEmpty)
        suggestions.update(templates, workCount: 4)
        #expect(suggestions.canRotate)
        #expect(suggestions.rows.map(\.key) == ["0", "1", "2"])
        suggestions.rotate()
        #expect(suggestions.rows.map(\.key) == ["3", "4", "5"])
        suggestions.rotate()
        #expect(suggestions.rows.map(\.key) == ["6", "0", "1"])
        suggestions.update(templates, workCount: 5)
        #expect(suggestions.rows.isEmpty)
        suggestions.toggle()
        suggestions.update(templates, workCount: 6)
        #expect(suggestions.rows.count == 3)
        suggestions.update(Array(templates.prefix(2)), workCount: 6)
        #expect(!suggestions.canRotate)
        #expect(Set(suggestions.rows.map(\.key)) == ["0", "1"])
        suggestions.toggle()
        #expect(suggestions.rows.isEmpty)
    }

    @Test func distinguishesMissingPluginFromTaskAndPermissionErrors() {
        #expect(TasksStore.isMissingPlugin("Plugin not found"))
        #expect(TasksStore.isMissingPlugin(" plugin not found: hermes-hq-push "))
        #expect(!TasksStore.isMissingPlugin("Task not found"))
        #expect(!TasksStore.isMissingPlugin("Permission denied"))
        #expect(!TasksStore.isMissingPlugin(nil))
    }

    @Test func optionalTasksPluginIsSeparateFromGatewayFailures() async {
        for (status, reason, missing) in [(404, "Plugin not found", true), (403, "Forbidden", false),
                                           (404, "Task not found", false), (500, "Server error", false)] {
            let client = PagesFakeClient { _ in throw httpError(status, reason) }
            let store = TasksStore(api: TasksAPI(client: client), account: client.account, directory: nil)
            await store.refresh()
            #expect(store.needsAddOn == missing)
            #expect(store.error == (missing ? nil : reason))
            #expect(client.log.map(\.path) == [TasksAPI.base])
        }
    }

    @Test func dashboardReusesJobsAndRejectsMissingGatewayCapabilities() {
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let scope = PagesScope(account: client.account)
        let store = JobsStore(client: client, account: client.account, directory: nil)
        store.readOnlyGateway = true
        let jobs = JobsViewController(store: store, scope: scope, services: fixture) { _ in UIViewController() }
        let pages = PagesTabs(services: FakeAppServices(), makeChat: { _ in UIViewController() }, host: UITabBarController())
        let dashboard = InkBotTasksController(pages: pages, jobs: jobs)
        let navigation = PageChrome.navigation(dashboard)
        dashboard.loadViewIfNeeded()
        let table = dashboard.view.subviews.flatMap { [$0] + $0.subviews }.compactMap { $0 as? UITableView }.first
        #expect(table != nil)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let control = table?.tableHeaderView?.subviews.compactMap { $0 as? InkBotListSegments }.first?.control
            #expect(control?.numberOfSegments == 3)
            #expect(control?.selectedSegmentIndex == 0)
            #expect(control?.accessibilityIdentifier == "inkbot.tasks.status")
        } else {
            #expect(table?.tableHeaderView == nil)
        }
        let views = dashboard.navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "inkbot.tasks.views" }
        #expect(views?.menu != nil)
        #expect(views?.isEnabled == true)
        #expect(dashboard.showBoard() == nil)
        #expect(dashboard.showTasks() == nil)
        #expect(dashboard.showGoals() == nil)
        dashboard.showJobs()
        dashboard.showJobs()
        #expect(navigation.viewControllers.count == 2)
        #expect(navigation.topViewController === jobs)
        #expect(jobs.store === store)
        #expect(jobs.scope === scope)
        #expect(jobs.isViewLoaded)
        #expect(client.log.allSatisfy { $0.method == "GET" })
    }

    @Test func libraryKeepsExistingAccountStoreAndNoCreationOnReadOnlyGateway() {
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let scope = PagesScope(account: client.account)
        let store = ArtifactsStore(client: client, account: client.account, directory: nil)
        let page = ArtifactsViewController(store: store, scope: scope, services: fixture) { _ in UIViewController() }
        page.isInkBotLibrary = true
        let stack = PageChrome.navigation(page)
        page.loadViewIfNeeded()
        #expect(stack.topViewController === page)
        #expect(page.store === store)
        #expect(page.scope === scope)
        #expect(page.title == String(localized: "Work Library"))
        let identifiers = page.navigationItem.rightBarButtonItems?.compactMap(\.accessibilityIdentifier) ?? []
        #expect(identifiers.contains("inkbot.library.filter"))
        let item = page.navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "inkbot.library.filter" }
        #expect(item?.menu != nil)
        if UIDevice.current.userInterfaceIdiom == .phone {
            let key = "inkbot.collections." + client.account.id
            let defaults = UserDefaults.standard
            let previous = defaults.object(forKey: key)
            defer { defaults.set(previous, forKey: key) }
            defaults.removeObject(forKey: key)
            let actions = page.libraryMenu()
            #expect(actions.count == 2)
            #expect(actions.compactMap { ($0 as? UIAction)?.accessibilityIdentifier } ==
                    ["library.select", "inkbot.library.layout"])

            defaults.set(["Review": ["example.md"]], forKey: key)
            let withCollection = page.libraryMenu()
            #expect(withCollection.count == 3)
            let folders = withCollection.compactMap { $0 as? UIMenu }
            #expect(folders.count == 1)
            #expect(folders.first?.children.map { $0.title } == ["Review"])
        }
        #expect(!identifiers.contains("inkbot.library.layout"))
        #expect(!identifiers.contains("tile.new"))
    }

    @Test func taskRoutesReuseOnlyTheCurrentStoreAndDestination() {
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let context = MorePages.Context(services: FakeAppServices(), pages: fixture, client: client,
                                        account: client.account, makeChat: { _ in UIViewController() })
        let store = TasksStore(api: TasksAPI(client: client), account: client.account, directory: nil)
        let replaced = TasksStore(api: TasksAPI(client: client), account: client.account, directory: nil)
        let goals = TasksViewController(store: store, context: context, pinnedView: .goals)
        #expect(goals.representsDashboardView(.goals, store: store))
        #expect(!goals.representsDashboardView(.goals, store: replaced))
        // Mac switches sections in the same controller. iPhone and iPad have a grouped root.
        #expect(goals.representsDashboardView(nil, store: store) == DeviceWord.isMac)
    }

    @Test func libraryUsesRelativeTimesOnlyForValidMilliseconds() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let current = now.timeIntervalSince1970 * 1000
        for invalid in [Double.nan, Double.infinity, -1, 0] {
            #expect(InkBotLibraryMetadata.time(invalid, now: now).isEmpty)
        }
        let hourAgo = InkBotLibraryMetadata.time(current - 3_600_000, now: now)
        #expect(!hourAgo.isEmpty)
        #expect(hourAgo != InkBotLibraryMetadata.time(current, now: now))
        #expect(InkBotLibraryMetadata.time(current + 60_000, now: now) == InkBotLibraryMetadata.time(current, now: now))
    }

    @Test func taskAndLibraryInsetsAdaptToNarrowLists() {
        #expect(InkBotListMetrics.inset(320) == 12)
        #expect(InkBotListMetrics.inset(390) == 20)
        #expect(InkBotListMetrics.height >= 44)
    }
}
