import SwiftUI
import UIKit

extension AIInbox {
    /// A nil profile is account-wide. Only explicit detail actions can open chat or a job.
    func open(from host: UIViewController, profile: String? = nil, jobs: JobsViewController? = nil,
              makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
        guard isCurrent, let navigation = (host as? UINavigationController) ?? host.navigationController else { return }
        let pages = MainTabController.current?.pages
        let scheduler = jobs ?? (pages?.services === services ? pages?.jobs ?? pages?.makeJobs() : nil)
        let controller = CronInboxViewController(inbox: self, profile: profile, jobs: scheduler) { [weak self, weak navigation] row in
            guard let self, self.isCurrent, let services = self.services, let navigation else { return }
            syncApprovals()
            guard let current = items.first(where: { $0.id == row.id }) else { return }
            let session: SessionSummary
            if let run = current.run {
                guard !run.running else { return }
                session = CronInboxAPI.sessionSummary(for: run)
            } else {
                guard let id = current.storedSessionId, !id.isEmpty, !current.profile.isEmpty else { return }
                session = SessionSummary(id: id, profile: current.profile, title: name(for: current.profile),
                                         preview: nil, lastActive: current.date, source: nil, unread: false, isRunning: true)
            }
            let chat = makeChat(services.chat(for: session))
            chat.navigationItem.largeTitleDisplayMode = .never
            ChatViewController.push(chat, on: navigation) {}
        }
        navigation.pushViewController(controller, animated: true)
    }
}

final class CronInboxViewController: UIHostingController<CronInboxView> {
    convenience init(store: CronInboxStore, profile: String?, onOpen: @escaping (CronInboxItem) -> Void) {
        self.init(inbox: AIInbox(store: store, profile: profile), profile: AIInbox.owner(profile), jobs: nil) { item in
            if let run = item.run { onOpen(run) }
        }
    }

    init(inbox: AIInbox, profile: String?, jobs: JobsViewController?, onOpen: @escaping (AIInbox.Item) -> Void) {
        super.init(rootView: CronInboxView(inbox: inbox, profile: profile))
        rootView.show = { [weak self] item in
            guard let self, let nav = self.navigationController, nav.topViewController === self else { return }
            let detail = AIInboxDetail(inbox: inbox, id: item.id, canViewJob: jobs != nil, onOpen: onOpen) { [weak self] run in
                guard let self, inbox.isCurrent, let jobs else { return false }
                return await jobs.openInboxJob(run, from: self)
            }
            let host = UIHostingController(rootView: detail)
            host.title = String(localized: "Notification")
            host.navigationItem.largeTitleDisplayMode = .never
            nav.pushViewController(host, animated: true)
            if item.unread { Task { await inbox.setRead(item, read: true) } }
        }
        title = String(localized: "AI Notifications")
        navigationItem.largeTitleDisplayMode = .never
        updateFilter()
    }

    private func updateFilter() {
        let filter = rootView.filter
        let choices = CronInboxView.Filter.allCases.filter { $0 != .approvals || rootView.inbox.services != nil }
        let menu = UIMenu(children: choices.map { choice in
            UIAction(title: choice.title, state: filter == choice ? .on : .off) { [weak self] _ in
                self?.rootView.filter = choice
                self?.updateFilter()
            }
        })
        let symbol = filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
        let button = UIBarButtonItem(image: UIImage(systemName: symbol), menu: menu)
        button.accessibilityIdentifier = "cron-inbox.filter"
        button.accessibilityLabel = String(localized: "Filter")
        button.accessibilityValue = filter.title
        navigationItem.rightBarButtonItem = button
    }

    @MainActor @preconcurrency required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

struct CronInboxView: View {
    enum Filter: CaseIterable {
        case all, unread, action, scheduled, approvals, archived

        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .unread: String(localized: "Unread")
            case .action: String(localized: "Needs Action")
            case .scheduled: String(localized: "Scheduled Tasks")
            case .approvals: String(localized: "Approvals")
            case .archived: String(localized: "Archived")
            }
        }

        func includes(_ item: AIInbox.Item) -> Bool {
            if item.archived { return self == .archived }
            switch self {
            case .all: return true
            case .unread: return item.unread
            case .action: return item.needsAction
            case .scheduled: return item.run != nil
            case .approvals: return item.run == nil
            case .archived: return false
            }
        }
    }

    let inbox: AIInbox
    let profile: String?
    var filter: Filter = .all
    var show: (AIInbox.Item) -> Void = { _ in }
    @Environment(\.scenePhase) var phase

    var body: some View {
        let visible = inbox.items.filter { (profile == nil || $0.profile == profile) && filter.includes($0) }
        List {
            if inbox.failed(profile: profile) {
                InkBotBanner(tone: .danger, title: String(localized: "Couldn’t Load Inbox"),
                             actionTitle: String(localized: "Try Again"), onAction: { Task { await inbox.refresh(profile: profile) } })
            }
            if !inbox.failedReads.isEmpty { AIInboxReadError(inbox: inbox) }
            Section {
                if visible.isEmpty {
                    if inbox.loading(profile: profile) { ProgressView() }
                    else if !inbox.failed(profile: profile) {
                        Text(filter == .unread ? String(localized: "All Caught Up") : String(localized: "No Notifications"))
                            .font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                ForEach(visible) { item in
                    AIInboxRow(item: item, inbox: inbox) { show(item) }
                }
            } header: {
                if filter != .all { Text(filter.title) }
            }
        }
        .settingsList()
        .refreshable { await inbox.refresh(profile: profile) }
        .task(id: phase) {
            guard phase == .active else { return }
            await inbox.refresh(profile: profile)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                inbox.syncApprovals()
            }
        }
        .accessibilityIdentifier("cron-inbox.list")
    }
}

struct AIInboxReadError: View {
    let inbox: AIInbox
    var body: some View {
        InkBotBanner(tone: .danger, title: String(localized: "Couldn’t Update Read Status"),
                     actionTitle: String(localized: "Try Again"), onAction: { Task { await inbox.retryReads() } })
    }
}

extension AIInbox.Item {
    var headline: String {
        if !preview.isEmpty { return preview }
        return run?.jobName ?? String(localized: "Approval needed")
    }

    @MainActor func source(in inbox: AIInbox) -> String {
        var parts = [run == nil ? String(localized: "Approvals") : String(localized: "Scheduled Run")]
        if let run, !preview.isEmpty { parts.append(run.jobName) }
        if !profile.isEmpty { parts.append(inbox.name(for: profile)) }
        if run?.running == true { parts.append(String(localized: "Running")) }
        return parts.joined(separator: " · ")
    }

    var archiveLabel: String { archived ? String(localized: "Unarchive") : String(localized: "Archive") }
    var actionLabel: String { needsAction ? String(localized: "Clear Needs Action") : String(localized: "Needs Action") }
    var readLabel: String { unread ? String(localized: "Mark Read") : String(localized: "Mark Unread") }
}

private struct AIInboxRow: View {
    let item: AIInbox.Item
    let inbox: AIInbox
    let show: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private func toggleRead() { Task { await inbox.setRead(item, read: item.unread) } }

    var body: some View {
        Button(action: show) {
            HStack(alignment: .top, spacing: dp(10)) {
                Circle().fill(item.unread ? Color.inkBotTint : Color.clear)
                    .frame(width: dp(8), height: dp(8)).padding(.top, dp(6)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(item.headline).font(Font.inkBot(.body, weight: item.unread ? .semibold : .regular))
                        .foregroundStyle(Color.inkBotLabel).lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                    Text(item.source(in: inbox)).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        if let date = item.date { Text(date, style: .relative) }
                        if item.needsAction { Label("Needs Action", systemImage: "flag.fill") }
                    }
                    .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, dp(4)).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .accessibilityValue(item.unread ? String(localized: "Unread") : "")
        .accessibilityActions { actions }
        .contextMenu { actions }
        .springSwipeActions(edge: .leading, onFullSwipe: toggleRead) {
            Button(SwipeTitle.short(item.readLabel), action: toggleRead).tint(Color.inkBotTint).accessibilityLabel(item.readLabel)
        }
        .springSwipeActions(edge: .trailing, onFullSwipe: { inbox.toggleArchive(item) }) {
            Button(SwipeTitle.short(item.archiveLabel)) { inbox.toggleArchive(item) }
                .tint(Color.inkBotTint).accessibilityLabel(item.archiveLabel)
        }
        .accessibilityIdentifier("cron-inbox.row.\(item.run?.sessionId ?? item.id)")
    }

    @ViewBuilder private var actions: some View {
        Button(item.readLabel, systemImage: item.unread ? "envelope.open" : "envelope.badge", action: toggleRead)
        if item.run != nil {
            Button(item.actionLabel, systemImage: item.needsAction ? "flag.slash" : "flag") { inbox.toggleAction(item) }
        }
        Button(item.archiveLabel, systemImage: item.archived ? "tray" : "archivebox") { inbox.toggleArchive(item) }
    }
}