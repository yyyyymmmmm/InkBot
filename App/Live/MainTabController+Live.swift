// [live] A job's Lock Screen progress, tapped: `<scheme>://job/<owner|id>` opens Jobs on that job's page
// (docs/spec/3x-jobs.md §12). A turn's opens its chat through the existing `<scheme>://session/<id>` link.

import UIKit

extension MainTabController {
    func openJob(_ key: String) {
        Task { @MainActor in
            // As a tapped alert does (spec S23): what is presented closes, a sheet with unsaved edits asks first.
            guard await clearForRoute() else { return }
            showScheduledJob(key)
        }
    }

    /// Keep the phone overview beneath details, including when the job is no longer cached.
    func showScheduledJob(_ key: String?) {
        #if targetEnvironment(macCatalyst)
        guard let jobs = showJobsPage(), let key else { return }
        jobs.loadViewIfNeeded()
        jobs.openDetail(key)
        #else
        guard let dashboard = openInkBotTool("jobs") as? InkBotTasksController, let key else { return }
        dashboard.jobs.openDetail(key, from: dashboard)
        #endif
    }

    #if targetEnvironment(macCatalyst)
    func showJobsPage() -> JobsViewController? {
        if let tasks = pages?.tasksController, let nav = tasks.navigationController, slotIndex(for: nav) != nil {
            if let split { split.switchPlace(to: nav) { self.show(nav) } } else { show(nav) }
            tasks.showJobs()
            return tasks.jobs
        }
        guard let more = pages?.more, let stack = more.navigationController, let index = slotIndex(for: stack) else {
            return nil
        }
        selectedIndex = index
        if let page = stack.topViewController as? JobsViewController {
            return page
        }
        if let page = more.openedPageOnScreen as? JobsViewController {
            if let nav = page.navigationController, nav.topViewController !== page {
                nav.popToViewController(page, animated: false)
            }
            return page
        }
        stack.popToRootViewController(animated: false)
        more.loadViewIfNeeded()
        let opened = more.open(rowId: "jobs")
        if let page = (stack.topViewController as? JobsViewController) ?? (opened as? JobsViewController) {
            return page
        }
        guard let page = pages?.makeJobs() else { return nil }
        stack.pushViewController(page, animated: false)
        return page
    }
    #endif
}
