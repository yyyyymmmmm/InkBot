import UIKit

/// A view of the active account's existing roster. Opening the space must not bind
/// another chat, mark anything read, replace the transcript's observer or poll.
@MainActor
final class InkSpaceSessions {
    private weak var app: AppModel?
    private weak var host: UIViewController?
    weak var space: InkAgentSpaceController?
    private weak var store: SessionStore?
    private let accountID: String?
    private let profile: String
    private var screen: ChatViewController? { host as? ChatViewController }
    private var live: LiveChatSession? { screen?.session as? LiveChatSession }
    private var observations: [NSObjectProtocol] = []
    private var activityObservation: ActivityObservation?
    private var update: Task<Void, Never>?
    private var changed: (() -> Void)?
    private var snapshot: [Entry]?
    private var activityTarget: Entry?
    private let intelligence = InkSpaceIntelligence()

    init(app: AppModel, screen: ChatViewController) {
        self.app = app
        host = screen
        store = app.sessionStore
        accountID = (screen.session as? LiveChatSession)?.account.id ?? app.account?.id
        profile = screen.session.profile.isEmpty ? "default" : screen.session.profile
    }

    init(app: AppModel, bot: Bot, from host: UIViewController) {
        self.app = app
        self.host = host
        store = app.sessionStore
        accountID = app.account?.id
        profile = bot.id.isEmpty ? "default" : bot.id
    }

    private var owner: AppModel? {
        guard let app, let accountID, accountID == app.account?.id,
              app.sessionStore === store, let host else { return nil }
        if let screen = host as? ChatViewController {
            guard SessionStripRules.sameBot(screen.session.profile, profile) else { return nil }
        }
        return app
    }

    func start(onChange: @escaping () -> Void) {
        stop()
        guard let app = owner else { return }
        changed = onChange
        let center = NotificationCenter.default
        var events = [SessionStrip.listChanged, LiveChatSession.turnCompleted, UIApplication.didBecomeActiveNotification]
        if DeviceWord.isMac { events.append(TasksHub.listDidChange) }
        for name in events {
            observations.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.invalidate() }
            })
        }
        if let runtime = live?.runtimeSessionId {
            activityObservation = app.activityStore?.observe(runtime) { [weak self] in self?.invalidate() }
        }
    }

    private func invalidate() {
        guard update == nil, changed != nil else { return }
        // Several sources can describe a single tool transition. Never redraw for each token.
        update = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            update = nil
            snapshot = nil
            changed?()
        }
    }

    func stop() {
        intelligence.cancel()
        changed = nil
        snapshot = nil
        update?.cancel()
        update = nil
        observations.forEach { NotificationCenter.default.removeObserver($0) }
        observations.removeAll()
        activityObservation?.cancel()
        activityObservation = nil
        store?.setBotChatsDrawer(self, shown: false)
    }

    isolated deinit { stop() }

    private enum Target: Equatable {
        case primary
        case chat(String)
        case unsaved
    }

    private struct Entry {
        let target: Target
        var title: String
        var date: Date?
        var preview: String?
        var result: String?
        var work: ListWork?
        var phase: String?
        var current: Bool = false
        var tools: [String] = []
        var artKey: String {
            switch target {
            case .primary: return "primary"
            case .unsaved: return "unsaved"
            case .chat(let id): return "session:" + id
            }
        }
        var priority: Int {
            switch work {
            case .waiting: 0
            case .delivery, .failure: 1
            case .running, .waking: 2
            case nil: 3
            }
        }
        var status: String? {
            if let work, work.moving { return phase ?? work.label }
            return work?.label
        }
    }

    private func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = RosterPreview.cleanPreviewText(text.prefix(512).split(whereSeparator: \.isNewline).joined(separator: " "))
        guard !line.isEmpty else { return nil }
        // Keep paths in the transcript. Only the filename belongs in the row.
        return line.replacingOccurrences(of: #"(?<!\S)(?:MEDIA:)?(?:~|\.)?/(?:[^\s/]+/)+([^\s/]+)"#,
                                         with: "$1", options: .regularExpression)
    }

    private func visibleChats(_ app: AppModel) -> [SessionSummary] {
        let current = live?.storedSessionId ?? live?.resolvedStoredId
        return SessionStripRules.phoneChats(bot: app.botStore?.bot(named: profile),
            sessions: app.sessionsOutsideKeptProjects(keeping: current), profile: profile,
            hidden: SessionStrip.phoneHiddenChats(app: app))
    }

    private func entries(_ app: AppModel) -> [Entry] {
        if let snapshot { return snapshot }
        let bot = app.botStore?.bot(named: profile)
        let ready = app.connection == .ready
        let current = live?.storedSessionId ?? live?.resolvedStoredId
        var list = visibleChats(app).map { row in
            let state = ListWork.chat(row, failed: store?.turnFailure(for: row) != nil)
            let preview = clean(row.preview)
            // A user's message or an optimistic outgoing draft is not an agent outcome.
            let result = row.previewFromUser || row.pending != nil ? nil : clean(row.lastResult) ?? preview
            return Entry(target: .chat(row.id), title: SessionRowView.title(row), date: row.lastActive,
                         preview: preview, result: result, work: ready || state == .delivery ? state : nil,
                         phase: clean(row.step))
        }
        if let bot {
            let preview = clean(bot.preview)
            let state = ListWork.agent(bot)
            list.insert(Entry(target: .primary, title: String(localized: "Main session"), date: bot.lastActive,
                              preview: preview, result: bot.previewPrefix == nil ? preview : nil,
                              work: ready || state == .delivery ? state : nil, phase: clean(bot.step)), at: 0)
        }
        if let screen {
            let primary = live?.isBotChat == true || (current != nil && current == bot?.canonicalSessionId)
            let target: Target = primary ? .primary : current.map(Target.chat) ?? .unsaved
            if !list.contains(where: { $0.target == target }) {
                let title = (screen.inkSpaceSessionTitle ?? screen.session.title).trimmingCharacters(in: .whitespacesAndNewlines)
                list.insert(Entry(target: target, title: title.isEmpty ? String(localized: "inkbot.space.newChat", defaultValue: "New Chat") : title), at: 0)
            }
            if let i = list.firstIndex(where: { $0.target == target }) {
                list[i].current = true
                if let selected = screen.inkSpaceSessionTitle, !selected.isEmpty { list[i].title = selected }
                let phase = ChatViewController.identityPhase(for: screen.session)
                let helpers = app.activityStore?.liveWorkStoredIds(profile: profile).contains(current ?? "") == true
                switch ChatViewController.identityActivity(for: screen.session, phase: phase, helpers: helpers) {
                case .work(let state): list[i].work = state
                case .thinking: list[i].work = .running
                case nil: break
                }
                if let phase, phase != String(localized: "Working…") || list[i].phase == nil {
                    list[i].phase = phase
                }
                // Read only tool names from the active turn already in memory. A
                // historical row must never trigger a transcript fetch for its icon.
                for message in screen.session.messages.suffix(16).reversed() {
                    if message.role == .user { break }
                    for case .tool(let tool) in message.parts.suffix(24).reversed()
                    where tool.outputRisk == nil && !ToolPresentation.isSilent(tool.name) {
                        if !list[i].tools.contains(tool.name) { list[i].tools.append(tool.name) }
                        if list[i].tools.count >= 6 { break }
                    }
                    if list[i].tools.count >= 6 { break }
                }
                if let last = screen.session.messages.last {
                    let date = last.latestTimestamp ?? last.timestamp
                    if (date ?? .distantPast) >= (list[i].date ?? .distantPast) {
                        list[i].date = date
                        if last.role == .assistant, !last.isStreaming, !last.interrupted, last.error == nil,
                           let text = last.parts.last, case .text(let answer) = text,
                           let result = clean(ReasoningTags.strip(String(answer.prefix(1024)), streaming: true)) {
                            list[i].result = result
                            list[i].preview = result
                        } else if last.role == .user {
                            list[i].result = nil
                        }
                    }
                }
            }
        }
        if changed != nil { snapshot = list }
        return list
    }

    private func firstActivity() -> Entry? {
        guard let app = owner else { return nil }
        return entries(app).filter { $0.work != nil }.min { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            if a.current != b.current { return a.current }
            return (a.date ?? .distantPast) > (b.date ?? .distantPast)
        }
    }

    var activity: String? {
        // Preserve the destination the user saw, even if a different session becomes
        // the busiest one while the cover is animating away.
        activityTarget = firstActivity()
        return activityTarget?.status
    }

    func openActivity() {
        if let activityTarget { open(activityTarget, process: true) }
    }

    func showHistory(_ visible: Bool) {
        store?.setBotChatsDrawer(self, shown: visible)
    }

    func rows(filter: String) -> [InkSpaceItem] {
        guard let app = owner else { return [] }
        return chats(entries(app), filter: filter.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// One recent entry per chat, task or file. Include only tasks the gateway
    /// has already attributed to this exact profile, with no fallback to a default agent.
    func activityRows(files: [(Date, InkSpaceItem)]) -> [InkSpaceItem] {
        guard let app = owner else { return [] }
        var feed = files
        let recent = entries(app).filter { $0.date != nil || $0.work != nil }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        for (index, entry) in recent.prefix(40).enumerated() {
            let date = entry.date ?? Date()
            let art = topic(for: entry, index: index)
            let item = InkSpaceItem(section: "", title: entry.title, detail: entry.status ?? String(localized: "Chat"),
                                    meta: ListTime.string(entry.date), icon: art.icon, topic: art,
                                    artKey: entry.artKey, id: "activity.chat.\(index)") { [weak self] in
                self?.open(entry, process: entry.work != nil)
            }
            feed.append((date, item))
        }
        if let context = MorePages.context, context.account.id == accountID, context.client === app.client,
           let tasks = TasksHub.loadedTasks(in: context) {
            for task in tasks where task.bot == profile {
                guard let date = TodoDates.moment(task.updatedAt) ?? TodoDates.moment(task.createdAt) else { continue }
                let item = InkSpaceItem(section: "", title: task.title,
                                        detail: task.isDone ? String(localized: "Completed") : String(localized: "Task"),
                                        meta: ListTime.string(date), icon: "checklist", topic: .checklist,
                                        artKey: "task:" + task.id, id: "activity.task") { [weak self, id = task.id] in
                    guard let self, let app = self.owner, let host = self.host, let space = self.space,
                          let root = AppRoot.tabs(host.viewIfLoaded?.window), root.services === app else { return }
                    space.leaveSpace(animated: !InkBotMotion.reduced) { [weak root, weak app, profile = self.profile] in
                        guard let root, let app, root.services === app, let current = MorePages.context,
                              current.account.id == app.account?.id, current.client === app.client,
                              TasksHub.loadedTasks(in: current)?.contains(where: { $0.id == id && $0.bot == profile }) == true else { return }
                        _ = TasksHub.open(taskID: id, root: root)
                    }
                }
                feed.append((date, item))
            }
        }
        return feed.sorted { $0.0 > $1.0 }.prefix(60).map { date, row in
            InkSpaceItem(section: dateLabel(date), title: row.title, detail: row.detail, meta: row.meta, icon: row.icon,
                         fileName: row.fileName, thumbnail: row.thumbnail, topic: row.topic, artKey: row.artKey, id: row.id, action: row.action)
        }
    }

    var canCreate: Bool {
        guard let app = owner, !app.readOnlyGateway, app.botStore?.bot(named: profile) != nil else { return false }
        return screen.map { app.newChatEnabled(for: $0.session) == true } ?? true
    }

    func create() {
        if canCreate { newChat(profile) }
    }

    private func dateLabel(_ date: Date?) -> String {
        let bucket = SessionGrouping.label(date, now: Date(), calendar: .current)
        return bucket.id == "today" ? String(localized: "Today") : bucket.title
    }

    private func topic(for entry: Entry, index: Int) -> InkSpaceTopic {
        guard let accountID else { return .conversation }
        return intelligence.topic(account: accountID, profile: profile, id: entry.artKey, title: entry.title,
                                  detail: entry.result, tools: entry.tools,
                                  infer: index < 12 && entry.work == nil && entry.target != .unsaved) { [weak self] in
            self?.invalidate()
        }
    }

    private func chats(_ entries: [Entry], filter: String) -> [InkSpaceItem] {
        var items: [InkSpaceItem] = []
        let matches = entries.filter { entry in
            filter.isEmpty || entry.title.localizedCaseInsensitiveContains(filter)
                || entry.preview?.localizedCaseInsensitiveContains(filter) == true
        }.sorted { a, b in
            if a.priority != b.priority { return a.priority < b.priority }
            return (a.date ?? .distantPast) > (b.date ?? .distantPast)
        }
        for (index, entry) in matches.enumerated() {
            let meta = entry.current ? String(localized: "Current") : ListTime.string(entry.date)
            let detail = entry.status ?? entry.preview
            let topic = self.topic(for: entry, index: index)
            let section = entry.work == nil ? dateLabel(entry.date) :
                entry.priority < 2 ? String(localized: "Needs You") : String(localized: "In Progress")
            items.append(InkSpaceItem(section: section, title: entry.title,
                                      detail: detail == entry.title ? nil : detail, meta: meta,
                                      icon: entry.current ? "checkmark" : topic.icon,
                                      topic: topic, artKey: entry.artKey, id: "inkbot.space.chat.\(index)") { self.open(entry, process: false) })
        }
        return items
    }

    private func newChat(_ id: String) {
        guard let app = owner, !app.readOnlyGateway, let host, host.navigationController?.topViewController === host,
              let bot = app.botStore?.bot(named: id) else { return }
        space?.revealChat {
            if let screen {
                guard app.newChatEnabled(for: screen.session) == true else { return false }
                return app.openNewChat(like: screen.session, draft: "", replacing: screen,
                                       keepBot: live?.isBotChat == true, animated: false)
            }
            push(app.newChat(for: bot), agent: true, app: app)
            return true
        }
    }

    /// Recheck membership before leaving. A stale row must not close the space.
    private func open(_ entry: Entry, process: Bool) {
        guard let app = owner, let host, host.navigationController?.topViewController === host else { return }
        if entry.current {
            if process, let screen, entry.priority >= 2,
               !screen.activity.turnHistory(endingAt: nil).isEmpty {
                screen.activity.openStepsSheet(forMessage: nil, from: space)
            } else {
                space?.leaveSpace(animated: !InkBotMotion.reduced)
            }
            return
        }
        switch entry.target {
        case .unsaved: return
        case .primary:
            guard let bot = app.botStore?.bot(named: profile) else { return }
            if let nav = screen?.navigationController, let existing = nav.viewControllers.dropLast().last(where: { vc in
                guard let chat = vc as? ChatViewController, let session = chat.session as? LiveChatSession else { return false }
                return session.account.id == accountID && session.isBotChat && SessionStripRules.sameBot(profile, session.profile)
            }) {
                space?.revealChat {
                    guard nav.popToViewController(existing, animated: false) != nil else { return false }
                    AppModel.markPane(nav)
                    return true
                }
                return
            }
            space?.revealChat {
                push(app.chat(for: bot), agent: true, app: app)
                return true
            }
        case .chat(let id):
            guard let row = visibleChats(app).first(where: { $0.id == id }) else { return }
            space?.revealChat {
                push(app.chat(for: row), agent: false, app: app)
                return true
            }
        }
    }

    private func push(_ model: any ChatSessionModel, agent: Bool, app: AppModel) {
        if let screen {
            SessionStrip.open(model, from: screen, app: app, isBotChat: agent, animated: false)
        } else if let navigation = host?.navigationController {
            let chat = app.makeChatScreen(model)
            SessionStrip.configurePhoneEntry(chat, agent: agent, services: app)
            chat.hidesBottomBarWhenPushed = true
            chat.navigationItem.largeTitleDisplayMode = .never
            ChatViewController.push(chat, on: navigation, animated: false) {}
        }
    }
}

/// A local visual hint, never a claim that a tool ran or a reason to change a
/// session's title. Prefer its topic over incidental words in the latest reply.
nonisolated enum InkSpaceTopic: String, CaseIterable {
    case calendar, mail, archive, route, notes, idea, checklist, reading, chart, image, code, web, document, conversation

    var icon: String {
        switch self {
        case .calendar: "InkSpaceCal"
        case .mail: "InkSpaceMail"
        case .archive: "InkSpaceFolder"
        case .route: "map"
        case .notes: "InkSpaceFile"
        case .idea: "InkSpaceHeart"
        case .checklist: "checklist"
        case .reading: "book"
        case .chart: "chart.bar"
        case .image: "InkSpacePhoto"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .web: "InkSpaceWorld"
        case .document: "InkSpaceFile"
        case .conversation: "InkSpaceTalk"
        }
    }

    private static let topics: [(Self, [String])] = [
        (.calendar, ["日程", "日历", "行程", "排期", "预约", "提醒", "calendar", "schedule", "appointment", "reminder"]),
        (.mail, ["邮件", "邮箱", "收件箱", "email", "emails", "mail", "inbox", "gmail"]),
        (.archive, ["备份", "归档", "压缩包", "文件夹", "backup", "archive", "folder", "zip"]),
        (.route, ["路线", "导航", "地图", "攻略", "route", "directions", "map"]),
        (.notes, ["笔记", "摘录", "便签", "note", "notes", "notebook"]),
        (.idea, ["灵感", "创意", "收藏", "想法", "idea", "ideas", "inspiration", "brainstorm"]),
        (.checklist, ["待办", "清单", "计划", "todo", "checklist", "plan", "tasks"]),
        (.reading, ["读书", "阅读", "文献", "论文", "研读", "read", "reading", "book", "papers"]),
        (.chart, ["数据分析", "统计", "图表", "报表", "chart", "analytics", "graph", "csv", "xlsx"]),
        (.image, ["照片", "图片", "绘图", "画图", "插画", "设计稿", "image", "photo", "png", "jpg", "jpeg", "webp"]),
        (.code, ["代码", "程序", "编译", "调试", "部署", "脚本", "code", "build", "debug", "git", "deploy", "swift", "python"]),
        (.web, ["网站", "网页", "站点", "域名", "巡检", "证书", "链接", "搜索", "服务器", "website", "site", "domain", "search", "web", "https", "http"]),
        (.document, ["文档", "文件", "报告", "周报", "日报", "纪要", "排版", "总结", "摘要", "report", "summary", "document", "pdf", "docx", "md"])
    ]

    private static func classify(_ text: String) -> Self? {
        let sample = text.prefix(192).lowercased()
        let tokens = Set(sample.split { !$0.isASCII || !$0.isLetter })
        for (topic, hints) in topics where hints.contains(where: { hint in
            hint.first?.isASCII == true ? tokens.contains(hint[...]) : sample.contains(hint)
        }) { return topic }
        return nil
    }

    static func resolve(title: String, detail: String?) -> Self {
        classify(title) ?? detail.flatMap(classify) ?? .conversation
    }
}
