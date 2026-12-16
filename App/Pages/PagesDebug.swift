// DEBUG-only launch hooks for the pages' screenshots and probes (compiled out of Release). Launch arguments:
//
// - `-InkBotPagesTab <n>`            select tab n (2 Jobs, 3 Kanban/Artifacts, 4 More) once the app is up
// - `-InkBotPagesOpenJob <id>`       …and push that job's detail (Jobs)
// - `-InkBotPagesNewJob YES|<key>`   …and open New Job (a blueprint key starts from that blueprint)
// - `-InkBotPagesEditJob <id>`       …and open Edit Job for that job
// - `-InkBotPagesJobScroll <where>`  …and scroll the job editor (`when`, `deliver`, `end`)
// - `-InkBotPagesOpenTask <title>`   …and open the Kanban task (or, on Tasks, the task) with that title
// - `-InkBotPagesTaskChat YES|<words>` …and open that task's own chat over it (Tasks), sending the words if given
// - `-InkBotPagesTaskPage YES`       …and open that task's Task Page (Tasks)
// - `-InkBotPagesNewTask YES`        …and open New Task (Kanban's, or Tasks')
// - `-InkBotPagesTasksSettings YES`  …and open Tasks Settings (on Tasks)
// - `-InkBotPagesTasksIdeas YES`     …and show Tasks' Inbox (the bot's ideas are at its foot)
// - `-InkBotPagesTasksView <key>`    …and show that Tasks view (today, upcoming, inbox, bots, or a list by its name)
// - `-InkBotPagesTasksScope <id>`     …and select a bot in that view
// - `-InkBotPagesTasksSearch <text>`  …and search within the selected scope
// - `-InkBotPagesEditList <name>`     …and open Edit List for that list (on Tasks)
// - `-InkBotPagesOpenGoal <title>`   [goals] …and show the Goals view (`-InkBotPagesTasksView goals` alone shows it), then open
//                                that goal's page (on Tasks)
// - `-InkBotPagesGoalSheet <which>`  [goals] …and, over that goal's page, open `update` (Update Number) or `edit` (Edit Goal);
//                                [goals steps 3-5] `page` (the Goal Page sheet), `chat` (the goal's chat takes the
//                                screen), `ask` (Ask for an Update), `team` (Edit Goal, scrolled to its bots);
//                                [goals step 6] `bots` (the team sheet)
// - `-InkBotPagesGoalPush <title>`   [goals step 4] …and open that goal as a tapped check-in push does (`request` "goal:<id>")
// - `-InkBotPagesNewGoal YES`        [goals] …and open New Goal (on Tasks)
// - `-InkBotPagesForgetGoalKeeps YES` [goals step 4] forget this device's Keep Going answers (`GoalKeptHere`) at launch
// - `-InkBotPagesForgetGoalPlanWith YES` [goals step 6] forget New Goal's last Who's helping? pick (`GoalPlanWithMemory`) at launch
// - `-InkBotPagesImportReminders N`  …and add N reminders to Reminders (0 adds none), then tap Import from Reminders (on Tasks)
// - `-InkBotPagesChip <status>`      …and pick that Kanban chip
// - `-InkBotPagesFilter <kind>`      …and pick that Artifacts segment (image, file, link)
// - `-InkBotPagesMore <row id>`      …and open that More row
// - `-InkBotPagesOpenArtifact <label>` …and open that artifact (Artifacts, wherever it lives)
// - `-InkBotPagesReadOnly YES`       refuse every page write, as a read-only gateway does (PagesTabs)
// - `-InkBotPagesOpenSession <id>`   open that stored chat as a tapped alert does (NotificationHub.open), 4 s after the tabs show
// - `-InkBotPagesBotsCopyOpen <id>` [more-bots] the hidden Bots list's copy (More › Bots; the Mac's Tools › Bots, `-InkBotPagesTab 1000`)
//                                opens that bot's chat, as a click on its row, 5 s after the tabs show
// - `-InkBotPagesWindow <w>x<h>`     [Mac AAA 2026-11-17] the window that size (a laptop's 1000x680), 2 s after the tabs show

#if DEBUG
import UIKit

@MainActor
enum PagesDebug {
    private static var defaults: UserDefaults { .standard }

    static func apply(_ pages: PagesTabs, host: UITabBarController) {
        if defaults.bool(forKey: "InkBotPagesForgetGoalKeeps") { GoalKeptHere.forget() }
        if defaults.bool(forKey: "InkBotPagesForgetGoalPlanWith") { GoalPlanWithMemory.forget() }
        if let stored = defaults.string(forKey: "InkBotPagesOpenSession") {
            Task { @MainActor in
                // Once signed in and on screen (a sign-in from the launch's environment comes late on the Mac).
                for _ in 0..<60 where MainTabController.current?.view.window == nil { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(4))
                NotificationHub.shared.open(stored, profile: nil)
            }
        }
        if let bot = defaults.string(forKey: "InkBotPagesBotsCopyOpen") {
            Task { @MainActor in
                for _ in 0..<60 where BotsViewController.copies.isEmpty { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(5))
                BotsViewController.copies.first { $0.viewIfLoaded?.window != nil }?.open(bot)
            }
        }
        #if targetEnvironment(macCatalyst)
        if let size = defaults.string(forKey: "InkBotPagesWindow")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            Task { @MainActor in
                for _ in 0..<60 where MainTabController.current?.view.window == nil { try? await Task.sleep(for: .milliseconds(500)) }
                try? await Task.sleep(for: .seconds(2))
                MainTabController.current?.view.window?.windowScene?.requestGeometryUpdate(
                    .Mac(systemFrame: CGRect(x: dp(80), y: dp(80), width: size[0], height: size[1]))) { _ in }
            }
        }
        #endif
        guard let tab = defaults.object(forKey: "InkBotPagesTab") as? Int ?? Int(defaults.string(forKey: "InkBotPagesTab") ?? "") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { showTab(tab, host: host, tries: 20) }
    }

    /// [taborder] n is the tab's tag (`InkBotTab`), its place only in the default order. [mac] A plugin page's place (1000
    /// on) comes once its bots' pages are read: tried again for up to 10 s.
    private static func showTab(_ tab: Int, host: UITabBarController, tries: Int) {
        guard let main = host as? MainTabController else { return }
        guard let place = main.placedTab(tagged: tab) else {
            // [Mac UI check 2026-11-13] A More page that isn't a place of its own here (Messaging, Webhooks,
            // Connectors, Import Sessions are More's rows on the Mac): opened from More, as a click on its row does.
            if (TabChoice.firstPageTag..<1000).contains(tab), let more = main.placedTab(tagged: InkBotTab.more.rawValue),
               case .page(let row)? = TabChoice(tag: tab) {
                main.show(more)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    ((more as? UINavigationController)?.viewControllers.first as? MoreViewController)?.open(rowId: row)
                }
                return
            }
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showTab(tab, host: host, tries: tries - 1) } }
            return
        }
        main.show(place)
        guard let nav = host.selectedViewController as? UINavigationController else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { follow(nav) }
    }

    /// `opened`: the page `-InkBotPagesMore` opened. [goals step 2] With two panes (an iPad) More stays the left pane's top
    /// and the page opens in the right one: follow that page, or this re-opened the row every 1.5 s (a new page each
    /// time, back on its first view) and no page hook below ever ran on an iPad.
    private static func follow(_ nav: UINavigationController, opened: UIViewController? = nil) {
        if opened == nil, let id = defaults.string(forKey: "InkBotPagesMore"), let more = nav.topViewController as? MoreViewController {
            let page = more.open(rowId: id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { follow(nav, opened: page) }
            return
        }
        let top = opened?.navigationController?.topViewController ?? nav.topViewController
        if let jobs = top as? JobsViewController, let id = defaults.string(forKey: "InkBotPagesOpenJob"),
           let job = jobs.store.jobs.first(where: { $0.id == id }) {
            jobs.openDetail(job.key)
        }
        if let jobs = top as? JobsViewController, let new = defaults.string(forKey: "InkBotPagesNewJob") {
            let blueprint = jobs.store.blueprintsByProfile.values.joined().first { $0.key == new }
            jobs.actions.newJob(from: jobs, blueprint: blueprint)
        }
        if let jobs = top as? JobsViewController, let id = defaults.string(forKey: "InkBotPagesEditJob"),
           let job = jobs.store.jobs.first(where: { $0.id == id }) {
            jobs.actions.edit(job, from: jobs)
        }
        if let kanban = top as? KanbanViewController {
            if let chip = defaults.string(forKey: "InkBotPagesChip") { kanban.store.picked(chip); kanban.reload(animated: false) }
            if let title = defaults.string(forKey: "InkBotPagesOpenTask"), let task = kanban.store.board?.allTasks.first(where: { $0.title == title }) {
                kanban.openTask(task.id)
            }
            if defaults.bool(forKey: "InkBotPagesNewTask") { kanban.newTask() }
        }
        // [tasks] The Tasks page (More › Tasks, or its own tab): waits for the list to load.
        if let tasks = top as? TasksViewController {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let title = defaults.string(forKey: "InkBotPagesOpenTask"), let task = tasks.store.tasks.first(where: { $0.title == title }) {
                    let words = defaults.string(forKey: "InkBotPagesTaskChat")
                    tasks.openTask(task.id, asking: words == "YES" ? "" : words)
                    if defaults.bool(forKey: "InkBotPagesTaskPage") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { TodoSheetModel.debugLast?.openPage() }
                    }
                }
                if defaults.bool(forKey: "InkBotPagesNewTask") { tasks.newTask() }
                if defaults.bool(forKey: "InkBotPagesTasksIdeas") { tasks.showIdeas() }
                if let key = defaults.string(forKey: "InkBotPagesTasksView") {
                    if let view = TodoView(key: key), !key.hasPrefix("list:") { tasks.show(view) }
                    else if let list = tasks.store.sections.first(where: { $0.name == key }) { tasks.show(.list(list.id)) }
                }
                if defaults.string(forKey: "InkBotPagesTasksScope") != nil || defaults.string(forKey: "InkBotPagesTasksSearch") != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        let page = tasks.navigationController?.topViewController as? TasksViewController ?? tasks
                        if let bot = defaults.string(forKey: "InkBotPagesTasksScope") { page.scope.set(bot) }
                        if let query = defaults.string(forKey: "InkBotPagesTasksSearch") { page.debugSearch(query) }
                    }
                }
                if defaults.bool(forKey: "InkBotPagesTasksSettings") { tasks.openSettings() }
                // [goals] A goal's page by its title, and a sheet over it.
                if let title = defaults.string(forKey: "InkBotPagesOpenGoal") {
                    tasks.debugOpenGoal(titled: title)
                    if let sheet = defaults.string(forKey: "InkBotPagesGoalSheet") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { GoalPageModel.debugLast?.debugOpen(sheet) }
                    }
                }
                if let title = defaults.string(forKey: "InkBotPagesGoalPush"),
                   let goal = tasks.store.goals.first(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                    NotificationHub.shared.openTask?("goal:" + goal.id, nil)
                }
                if defaults.bool(forKey: "InkBotPagesNewGoal") { tasks.show(.goals); tasks.newGoal() }
                if let name = defaults.string(forKey: "InkBotPagesEditList"), let list = tasks.store.sections.first(where: { $0.name == name }) {
                    tasks.debugEditList(list.id)
                }
                if let count = defaults.string(forKey: "InkBotPagesImportReminders").flatMap(Int.init) {
                    Task {
                        await TodoRemindersImport.seedForDebug(count)
                        tasks.importReminders()
                    }
                }
            }
        }
        if let artifacts = top as? ArtifactsViewController {
            if let kind = defaults.string(forKey: "InkBotPagesFilter") { artifacts.select(filter: ArtifactRecord.Kind(rawValue: kind)) }
            if let label = defaults.string(forKey: "InkBotPagesOpenArtifact") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if let record = artifacts.store.artifacts.first(where: { $0.label == label }) { artifacts.open(record) }
                }
            }
        }
    }
}

#endif
