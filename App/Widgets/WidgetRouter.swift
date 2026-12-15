// [tasks-widget] Where a Home Screen widget's tap takes the app (`WidgetLink`, HomeWidgetsKit/WidgetLinks.swift),
// handled by SceneDelegate.open before the app's other links:
//   widget/tasks     the Tasks page; widget/task that task's sheet; widget/new-task the New Task sheet
//   widget/open      the app, as it was
// Signed out there are no tabs: the app opens on its sign-in, and the link is dropped.

import UIKit

@MainActor enum WidgetRouter {
    /// A `widget` link. False: not one of ours.
    static func handle(_ url: URL, window: UIWindow? = nil) -> Bool {
        guard let link = WidgetLink.parse(url, scheme: AppIdentity.current.urlScheme) else {
            // Ours by its host, but not a link this build reads: the app opens, nothing more (never "isn't available").
            return url.scheme?.lowercased() == AppIdentity.current.urlScheme.lowercased() && url.host?.lowercased() == "widget"
        }
        AppLog.note("widgets", "opened from a widget: \(logWord(link))")
        Task { await open(link, window: window) }
        return true
    }

    private static func logWord(_ link: WidgetLink) -> String {
        switch link {
        case .tasks: "tasks"
        case .task: "task"
        case .newTask: "new task"
        case .open: "open"
        }
    }

    static func open(_ link: WidgetLink, window: UIWindow? = nil) async {
        guard link != .open else { return }
        guard let root = await tabs(in: window) else { AppLog.note("widgets", "no tabs to open the widget's link in"); return }
        let accountID = root.services.account?.id
        guard await root.clearForRoute() else { AppLog.note("widgets", "a sheet kept the widget's link from opening"); return }
        guard root.services.account?.id == accountID else { return }
        if let window, AppRoot.tabs(window) !== root { return }
        switch link {
        case .tasks:
            TasksHub.showPage(root: root)
        case .task(let id, let account):
            guard let accountID, account == WidgetAccount.key(accountID) else { TasksHub.showPage(root: root); return }
            TasksHub.open(taskID: id, root: root)
        case .newTask:
            TasksHub.newTask(root: root)
        case .open:
            break
        }
    }

    /// The tabs once they are on screen (a widget's tap may have launched the app): up to 10 s.
    private static func tabs(in window: UIWindow?) async -> MainTabController? {
        func resolve() -> MainTabController? {
            window == nil ? MainTabController.current : AppRoot.tabs(window)
        }
        for _ in 0..<50 {
            if let root = resolve(), root.pages?.more != nil { return root }
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return nil }
        }
        return resolve()
    }
}
