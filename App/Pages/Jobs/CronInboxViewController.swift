import SwiftUI
import UIKit

extension AIInbox {
    /// A nil profile is account-wide. Only explicit detail actions can open chat or a job.
    func open(from host: UIViewController, profile: String? = nil, jobs: JobsViewController? = nil,
              animated: Bool = true, makeChat: @escaping (any ChatSessionModel) -> UIViewController) {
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
        navigation.pushViewController(controller, animated: animated)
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
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone {
            hidesBottomBarWhenPushed = true
            rootView.archive = { [weak self] item in
                guard let self, self.viewIfLoaded?.window != nil else { return }
                let id = item.id
                let changed = inbox.setArchived(!item.archived, id: id)
                guard changed, !item.archived else { return }
                UndoPill.show(label: String(localized: "Archived"), in: self) {
                    _ = inbox.setArchived(false, id: id)
                }
            }
        }
        rootView.show = { [weak self] item in
            guard let self, let nav = self.navigationController, nav.topViewController === self else { return }
            let detail = AIInboxDetail(inbox: inbox, id: item.id, canViewJob: jobs != nil, onOpen: { [weak nav] selected in
                guard let top = nav?.topViewController as? UIHostingController<AIInboxDetail>,
                      top.rootView.id == selected.id, !top.isMovingFromParent else { return }
                onOpen(selected)
            }) { [weak nav] run in
                guard let top = nav?.topViewController as? UIHostingController<AIInboxDetail>,
                      top.rootView.id == item.id, !top.isMovingFromParent, inbox.isCurrent, let jobs else { return false }
                return await jobs.openInboxJob(run, from: top)
            }
            let host = UIHostingController(rootView: detail)
            host.title = phone ? String(localized: "inkbot.inbox.detail", defaultValue: "Message Details") : String(localized: "Notification")
            host.navigationItem.largeTitleDisplayMode = .never
            nav.pushViewController(host, animated: true)
            if item.unread { Task { await inbox.setRead(item, read: true) } }
        }
        title = phone ? String(localized: "Inbox") : String(localized: "AI Notifications")
        navigationItem.largeTitleDisplayMode = .never
        updateFilter()
    }

    private func updateFilter() {
        let filter = rootView.filter
        let choices = CronInboxView.Filter.allCases.filter { $0 != .approvals || rootView.inbox.services != nil }
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if phone { navigationItem.subtitle = filter == .all ? nil : filter.phoneTitle }
        let menu = UIMenu(options: phone ? .singleSelection : [], children: choices.map { choice in
            let action = UIAction(title: phone ? choice.phoneTitle : choice.title,
                                  state: filter == choice ? .on : .off) { [weak self] _ in
                self?.rootView.filter = choice
                self?.updateFilter()
            }
            action.accessibilityIdentifier = "cron-inbox.filter.\(choice.rawValue)"
            return action
        })
        let idleSymbol = phone ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle"
        let symbol = filter == .all ? idleSymbol : "line.3.horizontal.decrease.circle.fill"
        let button = UIBarButtonItem(image: InkGlyph.barImage(symbol), menu: menu)
        button.accessibilityIdentifier = "cron-inbox.filter"
        button.accessibilityLabel = String(localized: "Filter")
        button.accessibilityValue = phone ? filter.phoneTitle : filter.title
        navigationItem.rightBarButtonItem = button
    }

    @MainActor @preconcurrency required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not used")
    }
}

struct CronInboxView: View {
    enum Filter: String, CaseIterable {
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

        var phoneTitle: String {
            switch self {
            case .action: String(localized: "inkbot.inbox.action", defaultValue: "Needs Action")
            case .scheduled: String(localized: "inkbot.inbox.task", defaultValue: "Task Result")
            default: title
            }
        }

        var emptyTitle: String {
            switch self {
            case .unread: String(localized: "inkbot.inbox.unread.empty", defaultValue: "No Unread Messages")
            case .archived: String(localized: "inkbot.inbox.archived.empty", defaultValue: "No Archived Messages")
            case .action: String(localized: "All Caught Up")
            default: String(localized: "inkbot.inbox.empty", defaultValue: "No Messages")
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
    var archive: ((AIInbox.Item) -> Void)?
    var show: (AIInbox.Item) -> Void = { _ in }
    @Environment(\.scenePhase) var phase
    @State private var hasLoaded = false
    @State private var manualFailure = false

    var body: some View {
        let visible = inbox.items.filter { (profile == nil || $0.profile == profile) && filter.includes($0) }
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                phoneInbox(visible)
            } else {
                groupedInbox(visible)
            }
        }
        .refreshable { await refreshByHand() }
        .task(id: phase) {
            // A hosting controller may first appear before the scene becomes active.
            // Resolve the initial empty state even if the phase stays inactive.
            guard !hasLoaded || phase == .active else { return }
            await inbox.refresh(profile: profile, passive: true)
            guard !Task.isCancelled else { return }
            hasLoaded = true
            guard phase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                inbox.syncApprovals()
            }
        }
    }

    private func refreshByHand() async {
        await inbox.refresh(profile: profile)
        manualFailure = inbox.failed(profile: profile)
    }

    private func phoneInbox(_ visible: [AIInbox.Item]) -> some View {
        let failed = inbox.failed(profile: profile)
        let loading = inbox.loading(profile: profile)
        return List {
            // Passive refreshes never interrupt reading previously delivered messages.
            if !visible.isEmpty && manualFailure && failed && !loading {
                InkBotBanner(tone: .warning, title: String(localized: "Couldn’t Refresh"),
                             actionTitle: String(localized: "Try Again"), onAction: { Task { await refreshByHand() } })
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            if !inbox.failedReads.isEmpty {
                AIInboxReadError(inbox: inbox)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(visible) { item in
                AIInboxRow(item: item, inbox: inbox, archive: archive) { show(item) }
                    .listRowInsets(EdgeInsets(top: 0, leading: InkBotSpacing.cardInset,
                                              bottom: 0, trailing: InkBotSpacing.sectionGap))
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.inkBotPage)
        .inkBotGroupedPage()
        .accessibilityIdentifier("cron-inbox.list")
        .onChange(of: failed) { _, value in
            if !value { manualFailure = false }
        }
        .overlay {
            if visible.isEmpty && inbox.failedReads.isEmpty {
                if !hasLoaded && (loading || !inbox.hasSnapshot(profile: profile)) {
                    ProgressView().accessibilityLabel(String(localized: "Loading"))
                        .allowsHitTesting(false)
                } else if failed {
                    InkBotEmptyStateView(symbol: "tray", title: String(localized: "Couldn’t Load Inbox"), text: nil,
                                          primary: InkBotEmptyAction(String(localized: "Try Again"), identifier: "cron-inbox.retry") {
                                              Task { await refreshByHand() }
                                          })
                } else {
                    InkBotEmptyStateView(symbol: filter == .archived ? "archivebox" : "tray",
                                          title: filter.emptyTitle, text: nil)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("cron-inbox.empty")
                        .accessibilityLabel(filter.emptyTitle)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func groupedInbox(_ visible: [AIInbox.Item]) -> some View {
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

    var subject: String {
        guard let run else { return String(localized: "Approval needed") }
        guard !run.jobName.isEmpty, run.jobName != run.jobId, run.jobName != String(localized: "Scheduled Run") else {
            return String(localized: "inkbot.inbox.task", defaultValue: "Task Result")
        }
        return run.jobName
    }

    var archiveLabel: String { archived ? String(localized: "Unarchive") : String(localized: "Archive") }
    var actionLabel: String { needsAction ? String(localized: "Clear Needs Action") : String(localized: "Needs Action") }
    var readLabel: String { unread ? String(localized: "Mark Read") : String(localized: "Mark Unread") }
}

private struct AIInboxRow: View {
    let item: AIInbox.Item
    let inbox: AIInbox
    var archive: ((AIInbox.Item) -> Void)?
    let show: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private func toggleRead() { Task { await inbox.setRead(item, read: item.unread) } }
    private func toggleArchive() {
        if let archive { archive(item) } else { inbox.toggleArchive(item) }
    }

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            // The message alone opens details. Keep the swipe actions out of
            // the List row's automatic button activation and accessibility frame.
            Button(action: show) { message }
                .buttonStyle(.plain)
                .accessibilityValue(item.unread ? String(localized: "Unread") : "")
                .accessibilityIdentifier("cron-inbox.row.\(item.run?.sessionId ?? item.id)")
                .accessibilityActions { actions }
                .contextMenu { actions }
                .springSwipeActions(receipt: item.archived ? nil : String(localized: "Archived")) {
                    SwipeCommand(item.archiveLabel, item.archived ? "tray.fill" : "archivebox.fill",
                                 InkBotPalette.actionBlue, id: "cron-inbox.swipe.archive", action: toggleArchive)
                    SwipeCommand(item.readLabel, item.unread ? "envelope.open.fill" : "envelope.badge.fill",
                                 InkBotPalette.actionNeutral, id: "cron-inbox.swipe.read", action: toggleRead)
                }
        } else {
            groupedRow
        }
    }

    private var groupedRow: some View {
        Button(action: show) { grouped }
        .accessibilityValue(item.unread ? String(localized: "Unread") : "")
        .accessibilityActions { actions }
        .contextMenu { actions }
        .springSwipeActions(edge: .leading) {
            SwipeCommand(item.readLabel, item.unread ? "envelope.open.fill" : "envelope.badge.fill",
                         InkBotPalette.actionBlue, action: toggleRead)
        }
        .springSwipeActions {
            SwipeCommand(item.archiveLabel, item.archived ? "tray.fill" : "archivebox.fill",
                         InkBotPalette.actionBlue) { inbox.toggleArchive(item) }
        }
        .accessibilityIdentifier("cron-inbox.row.\(item.run?.sessionId ?? item.id)")
    }

    private var message: some View {
        let large = typeSize.isAccessibilitySize
        let headline = item.subject
        let preview = item.run == nil ? item.preview : RosterPreview.cleanPreviewText(item.preview)
        let flagged = item.run != nil && item.needsAction
        let owner = item.profile.isEmpty ? "" : inbox.name(for: item.profile)
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: InkBotSpace.s4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: InkBotSpace.s8))
        return HStack(alignment: .top, spacing: InkBotSpace.s8) {
            Circle().fill(item.unread ? Color.inkBotTint : Color.clear)
                .frame(width: InkBotSpace.s8, height: InkBotSpace.s8)
                .padding(.top, InkBotSpace.s6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: InkBotListStyle.textGap) {
                layout {
                    Text(verbatim: headline)
                        .font(Font.inkBot(.body, weight: item.unread ? .semibold : .medium))
                        .foregroundStyle(Color.inkBotLabel).lineLimit(large ? nil : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let date = item.date {
                        Text(verbatim: ListTime.string(date))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: !large, vertical: true)
                    }
                }
                if !preview.isEmpty && preview != headline {
                    Text(verbatim: preview)
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(large ? 4 : 2)
                }
                if !owner.isEmpty || flagged || item.run?.running == true {
                    layout {
                        if !owner.isEmpty {
                            Text(verbatim: owner).foregroundStyle(Color.inkBotLabel2).lineLimit(large ? nil : 1)
                        }
                        if flagged {
                            Label(CronInboxView.Filter.action.phoneTitle, systemImage: "flag.fill")
                                .foregroundStyle(Color.inkBotOrange).layoutPriority(1)
                        } else if item.run?.running == true {
                            Text("Running").foregroundStyle(Color.inkBotTintText).layoutPriority(1)
                        }
                    }
                    .font(Font.inkBot(.footnote))
                }
            }
        }
        .padding(.vertical, InkBotListStyle.compact ? InkBotSpace.s8 : InkBotSpace.s12)
        .frame(maxWidth: .infinity, minHeight: InkBotListStyle.minimumHeight, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var grouped: some View {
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

    @ViewBuilder private var actions: some View {
        Button(item.readLabel, systemImage: item.unread ? "envelope.open" : "envelope.badge", action: toggleRead)
        if item.run != nil {
            Button(item.actionLabel, systemImage: item.needsAction ? "flag.slash" : "flag") { inbox.toggleAction(item) }
        }
        Button(item.archiveLabel, systemImage: item.archived ? "tray" : "archivebox", action: toggleArchive)
    }
}
