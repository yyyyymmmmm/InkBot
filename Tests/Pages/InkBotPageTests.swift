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
    @Test func phoneReadingPositionSurvivesSearchAndCategoryChangesButNotScopeChanges() {
        let history = InkBotListHistory<String, String>()
        var captures = 0
        func move(_ section: String, query: String = "", scope: String = "a") -> InkBotListHistory<String, String>.Place? {
            history.move(to: section, scope: scope, query: query) {
                captures += 1
                return .init(depth: 450, anchor: ("weekly", -12), limit: 300)
            }
        }
        #expect(move("all") == nil)
        #expect(move("all") == nil)
        #expect(move("all", query: "a")?.depth == 0)
        #expect(move("all", query: "ab")?.depth == 0)
        #expect(move("all", query: "ab") == nil)
        #expect(move("all")?.anchor?.id == "weekly")
        #expect(captures == 1)
        #expect(move("images")?.depth == 0)
        let restored = move("all")
        #expect(restored?.depth == 450)
        #expect(restored?.limit == 300)
        #expect(restored?.anchor?.offset == -12)
        #expect(move("all", scope: "b")?.depth == 0)
        #expect(move("images", scope: "b")?.depth == 0)
    }

    @Test func phoneReadingPositionFollowsMovedItemAndClampsWhenContentShrinks() {
        let list = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 500))
        list.contentInset = UIEdgeInsets(top: 60, left: 0, bottom: 20, right: 0)
        list.contentSize = CGSize(width: 390, height: 1200)
        let position = InkBotListHistory<String, String>.Place(depth: 200, anchor: ("weekly", -12))
        position.restore(in: list) { _ in CGRect(x: 0, y: 300, width: 390, height: 80) }
        #expect(list.contentOffset.y == 252)
        list.contentSize.height = 530
        position.restore(in: list) { _ in nil }
        #expect(list.contentOffset.y == 50)
        list.contentSize.height = 120
        position.restore(in: list) { _ in nil }
        #expect(list.contentOffset.y == -60)
    }

    @Test func taskRowsFollowBackdropCards() {
        let cell = InkBotTaskRowCell(style: .default, reuseIdentifier: nil)
        cell.frame = CGRect(x: 0, y: 0, width: 390, height: 82)
        cell.configureRow(phone: true, carded: true, first: true, last: false)
        cell.layoutIfNeeded()
        #expect(cell.surface?.frame == cell.bounds.insetBy(dx: 16, dy: 0))
        #expect(cell.rowInset(for: cell.bounds.width) == 16 + InkBotSpacing.cardInset)
        #expect(cell.showsDivider)
        #expect(cell.surface?.open == .bottom)
        cell.configureRow(phone: true, carded: true, first: false, last: false)
        #expect(cell.surface?.open == [.top, .bottom])
        cell.configureRow(phone: true, carded: true, first: false, last: true)
        #expect(cell.surface?.open == .top)
        #expect(!cell.showsDivider)
        cell.configureRow(phone: true, carded: true, first: true, last: true)
        cell.frame.size.width = 320
        cell.layoutIfNeeded()
        #expect(cell.surface?.open == [])
        #expect(cell.surface?.frame == cell.bounds.insetBy(dx: 12, dy: 0))
        #expect(cell.rowInset(for: cell.bounds.width) == 12 + InkBotSpacing.cardInset)
        cell.configureRow(phone: true, carded: false, first: true, last: false)
        #expect(cell.surface == nil)
        #expect(cell.showsDivider)
        #expect(cell.rowInset(for: cell.bounds.width) == InkBotListMetrics.inset(cell.bounds.width))
        #expect(cell.backgroundView == nil)
        #expect(cell.backgroundColor == .clear)
        cell.configureRow(phone: false, carded: true, first: true, last: false)
        #expect(!cell.showsDivider)
        #expect(cell.surface == nil)
        #expect(cell.backgroundColor == InkBotPalette.panePage)
    }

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

    @Test func phoneTaskSourcesRespectCapabilitiesAndKeepSchedulesFirst() {
        typealias Dashboard = InkBotTasksController
        #expect(Dashboard.phoneSources([.jobs]) == [.jobs])
        #expect(Dashboard.phoneSources([.board, .jobs]) == [.jobs, .board])
        #expect(Dashboard.phoneSources(Dashboard.Source.allCases) == [.jobs, .todos, .board, .goals])
    }

    @Test func standaloneSchedulesKeepOneInboxWhenTheDrawerIsAbsent() throws {
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let jobs = JobsViewController(store: JobsStore(client: client, account: client.account, directory: nil),
                                      scope: PagesScope(account: client.account), services: fixture) { _ in UIViewController() }
        jobs.loadViewIfNeeded()
        let shared = try #require(AIInbox.shared(for: fixture))
        #expect(jobs.notificationInbox === shared)
        let entries = jobs.navigationItem.rightBarButtonItems?.filter { $0.accessibilityIdentifier == "jobs.inbox" } ?? []
        #expect(entries.count == 1)
        #expect(entries.first?.accessibilityLabel == String(localized: "Inbox"))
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

    private func descendant(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for child in view.subviews {
            if let match = descendant(id, in: child) { return match }
        }
        return nil
    }

    // These detached controllers do not receive a navigation appearance transition.
    private func layoutPhoneHeader(in view: UIView) throws -> InkBotHeader {
        let header = try #require(view.subviews.compactMap { $0 as? InkBotHeader }.first)
        header.isHidden = false
        header.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: InkBotHeaderMetrics.phoneListHeight)
        header.setNeedsLayout()
        view.setNeedsLayout()
        view.layoutIfNeeded()
        return header
    }

    @Test func phoneCategoriesAlignAcrossPageContainers() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let scope = PagesScope(account: client.account)
        let services = FakeAppServices()
        let pages = PagesTabs(services: services, makeChat: { _ in UIViewController() }, host: UITabBarController())
        let jobs = JobsViewController(store: JobsStore(client: client, account: client.account, directory: nil),
                                      scope: scope, services: fixture) { _ in UIViewController() }
        let bots = BotsViewController(services: services) { _ in UIViewController() }
        let dashboard = InkBotTasksController(pages: pages, jobs: jobs)
        let store = ArtifactsStore(client: client, account: client.account, directory: nil)
        let library = ArtifactsViewController(store: store, scope: scope, services: services) { _ in UIViewController() }
        library.isInkBotLibrary = true
        let roots: [(UIViewController, String)] = [(bots, "bots.search"), (dashboard, "inkbot.tasks.search"),
                                                  (library, "artifacts.search")]
        let cases: [(CGFloat, UIContentSizeCategory)] = [
            (390, .large), (320, .extraSmall), (369, .accessibilityExtraExtraExtraLarge), (370, .large)
        ]
        for (width, category) in cases {
            let inset: CGFloat = width < 370 ? 12 : 20
            let headingFont = InkBotFont.scaled(18, weight: .semibold, like: .headline, category: category)
            let selected = InkBotFont.scaled(13, weight: .semibold, like: .footnote, category: category)
            for (root, searchID) in roots {
                root.loadViewIfNeeded()
                root.view.frame = CGRect(x: 0, y: 0, width: width, height: 844)
                root.view.traitOverrides.preferredContentSizeCategory = category
                root.view.updateTraitsIfNeeded()
                let header = try layoutPhoneHeader(in: root.view)
                let children = root.view.subviews.flatMap { $0.subviews }
                let strip = try #require(children.compactMap { $0 as? InkBotListSegments }.first)
                let title = try #require(header.subviews.compactMap { $0 as? UILabel }.first)
                let search = try #require(descendant(searchID, in: header) as? UIButton)
                let searchFrame = search.convert(search.bounds, to: root.view)
                strip.layoutIfNeeded()
                let control = strip.control
                let rect = control.convert(control.bounds, to: root.view)
                let heading = title.convert(title.bounds, to: root.view)
                #expect(heading.midX == width / 2)
                #expect(title.font.pointSize == min(23, headingFont.pointSize))
                #expect(control.drawnFont.pointSize == selected.pointSize)
                #expect(searchFrame.minX == inset && searchFrame.maxX == width - inset)
                #expect(searchFrame.height >= 44)
                #expect(searchFrame.minY - heading.maxY == InkBotHeaderMetrics.searchGap)
                #expect(rect.minY - searchFrame.maxY == InkBotSpacing.controlGap)
                #expect(rect.height == max(44, ceil(selected.lineHeight) + 16))
                #expect(rect.height == strip.bounds.height)
                #expect(control.frame.minX == inset)
                #expect(abs(strip.contentSize.width - control.frame.maxX - inset) < 0.01)
                #expect(strip.bounds.width == width)
                if root === dashboard {
                    let button = try #require(descendant("inkbot.tasks.views", in: header) as? UIButton)
                    let bounds = button.convert(button.bounds, to: root.view)
                    #expect(bounds.width >= 44 && bounds.height == 44)
                    #expect(bounds.minX >= heading.maxX)
                    #expect(bounds.maxX == width - inset)
                    #expect(button.accessibilityValue == InkBotTasksController.Status.enabled.title)
                }
            }
        }
    }

    @Test func dashboardReusesJobsAndRejectsMissingGatewayCapabilities() throws {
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
            #expect(control?.numberOfSegments == 1)
            #expect(control?.selectedSegmentIndex == 0)
            #expect(control?.accessibilityIdentifier == "inkbot.tasks.source")
            dashboard.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            let header = try layoutPhoneHeader(in: dashboard.view)
            let filter = try #require(descendant("inkbot.tasks.views", in: header) as? UIButton)
            #expect(filter.showsMenuAsPrimaryAction)
            #expect(filter.menu != nil)
            #expect(filter.frame.width >= 44)
            #expect(filter.frame.height == 44)
            #expect(filter.accessibilityValue == InkBotTasksController.Status.enabled.title)
            #expect(filter.currentImage != nil)
            if let table { #expect(strips.first?.isDescendant(of: table) == false) }
            let heading = dashboard.view.subviews.flatMap { $0.subviews.compactMap { $0 as? UILabel } }
                .first { $0.text == String(localized: "inkbot.iphone.tasks.title", defaultValue: "Tasks") }
            #expect(heading != nil)
            #expect(heading?.numberOfLines == 1)
            #expect(heading?.accessibilityTraits.contains(.header) == true)
        } else {
            #expect(table?.tableHeaderView == nil)
        }
        let views = dashboard.navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "inkbot.tasks.views" }
        if UIDevice.current.userInterfaceIdiom == .phone {
            #expect(views == nil)
        } else {
            #expect(views?.menu != nil)
            #expect(views?.isEnabled == true)
        }
        #expect(dashboard.showBoard() == nil)
        #expect(dashboard.showTasks() == nil)
        #expect(dashboard.showGoals() == nil)
        dashboard.showJobs()
        dashboard.showJobs()
        if UIDevice.current.userInterfaceIdiom == .phone {
            #expect(navigation.viewControllers.count == 1)
            #expect(navigation.topViewController === dashboard)
        } else {
            #expect(navigation.viewControllers.count == 2)
            #expect(navigation.topViewController === jobs)
            #expect(jobs.isViewLoaded)
        }
        #expect(jobs.store === store)
        #expect(jobs.scope === scope)
        #expect(client.log.allSatisfy { $0.method == "GET" })
    }

    @Test func phoneRepeatedScheduleTapKeepsOneDetailAndReturnsDirectlyToSource() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let fixture = InkBotPageFixture()
        let client = fixture.client
        client.respond { request in
            guard request.path == JobsStore.listPath else { return .object([:]) }
            return .array([["id": "brief", "profile": "otto", "state": "scheduled"]])
        }
        let store = JobsStore(client: client, account: client.account, directory: nil)
        await store.refresh()
        let job = try #require(store.job(key: "otto|brief"))
        let jobs = JobsViewController(store: store, scope: PagesScope(account: client.account),
                                      services: fixture) { _ in UIViewController() }
        let source = UIViewController()
        let stack = UINavigationController(rootViewController: source)
        jobs.openDetail(job.key, from: source)
        let detail = try #require(stack.topViewController as? JobDetailViewController)
        jobs.openDetail(job.key, from: source)
        #expect(stack.topViewController === detail)
        #expect(stack.viewControllers.count == 2)
        stack.popViewController(animated: false)
        #expect(stack.topViewController === source)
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
        if UIDevice.current.userInterfaceIdiom == .phone {
            let item = page.navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "library.select" }
            #expect(item?.primaryAction?.image != nil)
            #expect(item?.menu == nil)
            #expect(!identifiers.contains("inkbot.library.filter"))
        } else {
            let item = page.navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "inkbot.library.filter" }
            #expect(item?.menu != nil)
        }
        #expect(!identifiers.contains("inkbot.library.layout"))
        #expect(!identifiers.contains("tile.new"))
    }

    @Test func libraryActionsStayInlineAndHonorSourceAndWriteAccess() throws {
        let fixture = InkBotPageFixture()
        let client = fixture.client
        let store = ArtifactsStore(client: client, account: client.account, directory: nil)
        let page = ArtifactsViewController(store: store, scope: PagesScope(account: client.account),
                                            services: fixture) { _ in UIViewController() }
        page.isInkBotLibrary = true
        let file = ArtifactRecord(id: "sample", kind: .file, value: "notes.md", href: "notes.md",
                                  label: "notes.md", sessionId: "s1", profile: "default", sessionTitle: "Notes", timestamp: 1000)
        let readOnly = page.menu(for: file, missing: false).children.compactMap { $0 as? UIMenu }
        #expect(readOnly.allSatisfy { $0.options.contains(.displayInline) && !$0.children.isEmpty })
        let conversation = try #require(readOnly.first)
        #expect(conversation.children.count == 1)
        #expect(!readOnly.flatMap { $0.children }.contains { ($0 as? UIAction)?.accessibilityIdentifier == "library.ask" })
        fixture.readOnlyGateway = false
        let writable = page.menu(for: file, missing: false).children.compactMap { $0 as? UIMenu }
        let ask = try #require(writable.first?.children.first as? UIAction)
        let remove = try #require(writable.last?.children.last as? UIAction)
        #expect(ask.accessibilityIdentifier == "library.ask")
        #expect(remove.attributes.contains(.destructive))
        let missing = page.menu(for: file, missing: true).children.compactMap { $0 as? UIMenu }
        #expect(!missing.flatMap { $0.children }.contains { ($0 as? UIAction)?.accessibilityIdentifier == "library.ask" })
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
