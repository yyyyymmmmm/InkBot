import Testing
import UIKit
@testable import InkBot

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

    @Test func phoneUsesScheduleLifecycleAndStableOrder() {
        typealias Schedule = InkBotTasksController.Schedule
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        func row(_ id: String, state: String, next: String? = nil, running: Bool = false) -> Schedule {
            var job = CronJob(id: id)
            job.state = state
            job.nextRunAt = next
            job.lastStatus = "ok"
            job.lastRunAt = "2023-11-13T11:00:00Z"
            return Schedule(job, attention: JobAttention(job, now: now), running: running)
        }
        let daily = row("daily", state: "scheduled", next: "2023-11-16T09:00:00Z")
        let weekly = row("weekly", state: "scheduled", next: "2023-11-18T10:00:00Z")
        let issue = row("issue", state: "error")
        let running = row("running", state: "scheduled", running: true)
        let unknown = row("unknown", state: "scheduled")
        let sorted = [unknown, weekly, running, daily, issue].sorted { $0.precedes($1) }
        #expect(sorted.map(\.job.id) == ["issue", "running", "daily", "weekly", "unknown"])
        #expect(daily.section == .scheduled)
        #expect(row("done", state: "completed", running: true).section == .completed)
        #expect(row("off", state: "disabled", running: true).section == .paused)
    }

    @Test func compactCadenceKeepsComplexPlansIntact() {
        var job = CronJob(id: "interval")
        job.schedule = CronSchedule(kind: "cron", expr: "0 8 * * *")
        #expect(JobWords.scheduleCadence(job) == String(localized: "Every day"))
        job.schedule = CronSchedule(kind: "cron", expr: "0 8,14 * * 1-5")
        #expect(JobWords.scheduleCadence(job) == JobWords.scheduleWords(job))
    }

    @Test func scheduleIconsUseOnlyExplicitTaskIdentity() {
        var job = CronJob(id: "custom")
        job.deliver = "slack"
        job.prompt = "GitHub report"
        #expect(ScheduleIcon.resolve(job) == .schedule)
        job.name = "GitHub PR"
        #expect(ScheduleIcon.resolve(job) == .brand(.github))
        job.name = "github-proxy"
        #expect(ScheduleIcon.resolve(job) == .schedule)
        job.name = "整理项目晨报"
        #expect(ScheduleIcon.resolve(job) == .morning)
        job.name = "🔔 自定义任务"
        #expect(ScheduleIcon.resolve(job).title(job.name!) == "自定义任务")
        job.name = "Backup"
        job.noAgent = true
        job.script = "backup.sh"
        #expect(ScheduleIcon.resolve(job) == .script)
    }

    @Test func distinguishesMissingPluginFromTaskAndPermissionErrors() {
        #expect(TasksStore.isMissingPlugin("Plugin not found"))
        #expect(TasksStore.isMissingPlugin(" plugin not found: inkbot-bridge "))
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
            // The title and segments are pinned above the list, not a table header that scrolls away.
            #expect(table?.tableHeaderView == nil)
            let strips = dashboard.view.subviews.flatMap { [$0] + $0.subviews }.compactMap { $0 as? InkBotListSegments }
            let control = strips.first?.control
            #expect(strips.count == 1)
            #expect(control?.numberOfSegments == 3)
            #expect(control?.selectedSegmentIndex == 0)
            #expect(control?.accessibilityIdentifier == "inkbot.tasks.status")
            if let table { #expect(strips.first?.isDescendant(of: table) == false) }
            let heading = dashboard.view.subviews.flatMap { $0.subviews.compactMap { $0 as? UILabel } }
                .first { $0.text == "Task Overview" }
            #expect(heading != nil)
            #expect(heading?.numberOfLines == 1)
            #expect(heading?.accessibilityTraits.contains(.header) == true)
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
            // Collections are gone: the menu is Select and Layout, even with an old saved folder in defaults.
            let key = "inkbot.collections." + client.account.id
            let defaults = UserDefaults.standard
            let previous = defaults.object(forKey: key)
            defer {
                if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            defaults.set(["Review": ["example.md"]], forKey: key)
            let actions = page.libraryMenu()
            #expect(actions.count == 2)
            #expect(actions.compactMap { ($0 as? UIAction)?.accessibilityIdentifier } ==
                    ["library.select", "inkbot.library.layout"])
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
