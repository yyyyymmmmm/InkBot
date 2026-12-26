// [all-gateways] DEBUG demo harness (`-InkBotDemoAllGateways`): runs the REAL `AppModel`, `MultiGatewayPool`,
// `BotsViewController`, `MacSidebar`, `MacWorkspaceBar`, `GatewayTitleSwitcher`, `MacOpenQuickly`, and
// `NotificationHub` against 3 in-memory stand-in gateways (Mac Studio, sleeping Cloud, OpenClaw Lab) without
// touching Keychain or real accounts. Optional `-InkBotDemoAllGatewaysSnap <dir>` saves live window PNGs and exits.

#if DEBUG
import Foundation
import Synchronization
import UIKit

@MainActor enum AllGatewaysDemo {
    /// Holds the active demo `AppModel` for the lifetime of the launch.
    private static var activeModel: AppModel?

    static func install(in window: UIWindow) -> MainTabController {
        Haptics.installProbeIfAsked()
        let vault = AccountVault(
            service: "hqn.demo.allgateways.\(UUID().uuidString)",
            signedOutKey: "hqn.demo.allgateways.signedOut.\(UUID().uuidString)"
        )
        let store = AccountStore(vault: vault)

        let studioStored = StoredAccount(
            url: "https://studio.example.com",
            username: "demo",
            cookies: [SavedCookie(name: "session", value: "demo-studio", domain: "studio.example.com", secure: true)],
            label: "Mac Studio",
            engine: .hermes
        )
        let homeStored = StoredAccount(
            url: "https://home.example.com",
            username: "demo",
            cookies: [SavedCookie(name: "session", value: "demo-home", domain: "home.example.com", secure: true)],
            label: "Home Server",
            engine: .hermes
        )
        let cloudStored = StoredAccount(
            url: "https://demo.agents.nousresearch.com",
            username: "demo",
            cookies: [SavedCookie(name: "session", value: "demo-cloud", domain: "demo.agents.nousresearch.com", secure: true)],
            label: "Cloud",
            engine: .hermes
        )
        var openClawStored = StoredAccount(
            url: "https://lab.example.com",
            username: "demo",
            cookies: nil,
            label: "OpenClaw Lab",
            engine: .openclaw
        )
        openClawStored.openclaw = OpenClawCredentials(
            token: "demo-openclaw",
            devicePrivateKey: Data(repeating: 1, count: 32),
            clientId: "openclaw-demo"
        )

        try? store.save(studioStored)
        try? store.save(homeStored)
        try? store.save(cloudStored)
        try? store.save(openClawStored)

        let studioAccount = studioStored.gatewayAccount!
        let homeAccount = homeStored.gatewayAccount!
        let cloudAccount = cloudStored.gatewayAccount!
        _ = try? store.select(studioAccount)

        // Reset clean demo ordering & fold state and turn All Gateways Together ON (Hermes gateways only).
        GatewayGroupPrefs.order = [studioAccount.id, cloudAccount.id, homeAccount.id]
        for id in [studioAccount.id, cloudAccount.id, homeAccount.id] {
            GatewayGroupPrefs.setCollapsed(id, false)
        }
        AllGatewaysMode.isOn = true

        // Mark the Cloud gateway as sleeping so we demonstrate the no-auto-wake guardrail with cached bots.
        CloudSleepTracker.shared.reset()
        CloudSleepTracker.shared.markSleeping(cloudAccount.baseURL)

        let now = Date().timeIntervalSince1970
        let fixtures: [String: DemoGatewayFixture] = [
            studioAccount.id: DemoGatewayFixture(
                account: studioAccount,
                profiles: [
                    makeProfile(
                        name: "default", displayName: "Hermes", role: String(localized: "General assistant"),
                        pinned: true, sessionId: "studio-default-s1",
                        preview: String(localized: "Ready when you are — all 3 gateways are visible together."),
                        lastActive: now - 45, messageCount: 4
                    ),
                    makeProfile(
                        name: "otto", displayName: "Otto", role: String(localized: "Code & ops"),
                        pinned: true, sessionId: "studio-otto-s1",
                        preview: String(localized: "Unit tests passed (50/50) on Mac Catalyst & iOS."),
                        lastActive: now - 180, messageCount: 6
                    ),
                    makeProfile(
                        name: "herald", displayName: "Herald", role: String(localized: "Docs & release notes"),
                        pinned: false, sessionId: "studio-herald-s1",
                        preview: String(localized: "Drafted the release checklist for this build."),
                        lastActive: now - 900, messageCount: 2
                    ),
                ],
                activeProfiles: ["otto"],
                transcripts: [
                    "studio-default-s1": [
                        ("user", "Show me how All Gateways Together works."),
                        ("assistant", "Mac Studio is focused as Primary. Cloud stays sleeping until you tap Wake or open one of its bots, and OpenClaw Lab stays live in MultiGatewayPool."),
                    ],
                    "studio-otto-s1": [
                        ("user", "Run the multi-gateway unit test suite."),
                        ("assistant", "All 50 tests across Milestones 1–4 passed with zero warnings on both iOS Simulator and Mac Catalyst."),
                    ],
                    "studio-herald-s1": [
                        ("user", "Summarize the All Gateways toggle."),
                        ("assistant", "It lives in Settings → Gateways and the Gateway Switcher menu. Turning it off tears down secondary sockets and restores single-gateway mode completely."),
                    ],
                ]
            ),
            cloudAccount.id: DemoGatewayFixture(
                account: cloudAccount,
                profiles: [
                    makeProfile(
                        name: "default", displayName: "Hermes", role: String(localized: "Cloud assistant"),
                        pinned: true, sessionId: "cloud-default-s1",
                        preview: String(localized: "Cached roster — tap Wake or open to connect live."),
                        lastActive: now - 3600, messageCount: 2
                    ),
                    makeProfile(
                        name: "wren", displayName: "Wren", role: String(localized: "Research"),
                        pinned: false, sessionId: "cloud-wren-s1",
                        preview: String(localized: "Saved research digest from yesterday afternoon."),
                        lastActive: now - 7200, messageCount: 2
                    ),
                ],
                activeProfiles: [],
                transcripts: [
                    "cloud-default-s1": [
                        ("user", "Are you awake now?"),
                        ("assistant", "Yes! Cloud stayed asleep while idle and woke on demand when you opened this chat."),
                    ],
                    "cloud-wren-s1": [
                        ("user", "Pull up yesterday's research notes."),
                        ("assistant", "Here is the saved digest from Cloud — promoted seamlessly with zero list flicker."),
                    ],
                ]
            ),
            homeAccount.id: DemoGatewayFixture(
                account: homeAccount,
                profiles: [
                    makeProfile(
                        name: "juno", displayName: "Juno", role: String(localized: "Automation"),
                        pinned: false, sessionId: "home-juno-s1",
                        preview: String(localized: "Overnight check finished — 3 items ready for review."),
                        lastActive: now - 120, messageCount: 3
                    ),
                    makeProfile(
                        name: "ivy", displayName: "Ivy", role: String(localized: "Triage"),
                        pinned: false, sessionId: "home-ivy-s1",
                        preview: String(localized: "Queue is clear and sensors are green."),
                        lastActive: now - 2400, messageCount: 2
                    ),
                ],
                activeProfiles: [],
                transcripts: [
                    "home-juno-s1": [
                        ("user", "Status report from Home Server?"),
                        ("assistant", "Promoted via MultiGatewayPool without closing Mac Studio's socket, and Tools refreshed to Home Server automatically."),
                    ],
                    "home-ivy-s1": [
                        ("user", "Anything waiting in triage?"),
                        ("assistant", "All clear — nothing urgent right now."),
                    ],
                ]
            ),
        ]

        // Pre-seed disk cache for the sleeping Cloud gateway so its cached bots paint immediately without dialing.
        try? FileManager.default.createDirectory(at: AppModel.listsCacheDirectory, withIntermediateDirectories: true)
        if let cloudFixture = fixtures[cloudAccount.id] {
            let cacheFile = RosterCacheFile(at: now, profiles: cloudFixture.profiles)
            RosterDisk.write(cacheFile, to: RosterDisk.url(AppModel.listsCacheDirectory, RosterDisk.rosterKind, cloudAccount))
        }

        let signIn = SignInService(store: store)
        signIn.debugClientFactory = { (account: GatewayAccount) -> (any GatewayClient)? in
            guard let fixture = fixtures[account.id] else { return nil }
            return DemoMultiGatewayClient(fixture: fixture)
        }

        let model = AppModel(signIn: signIn)
        activeModel = model
        if UserDefaults.standard.bool(forKey: "InkBotDemoSessions") { M2Wiring.install(model: model) }
        model.activate(studioAccount)
        if UserDefaults.standard.bool(forKey: "InkBotUnreadBadgeQA") {
            // Only the mock account/transport: show an unread canonical chat after its first roster loads.
            Task { @MainActor [weak model] in
                for _ in 0..<25 {
                    guard let model else { return }
                    if let otto = model.bots.first(where: { $0.id == "otto" && $0.unreadMessageCount == 3 }),
                       let store = model.botStore {
                        store.markUnread(otto)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
        #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "InkBotPreviewSyncTest") {
            Task { @MainActor [weak model] in
                for turn in 0..<3 {
                    try? await Task.sleep(for: .seconds(2))
                    guard let store = model?.sessionStore else { return }
                    store.adoptSynced(["recentPreview": false], merge: turn == 0 ? .firstContact : .replace, base: nil)
                    await store.refresh()
                }
            }
        }
        #endif
        if UserDefaults.standard.bool(forKey: "InkBotListPreview") {
            model.sessionStore?.setNeedsInput(["demo-chat-0", "demo-chat-4"], details: [
                SessionStore.writeKey(id: "demo-chat-0", profile: "default"): "等待你确认发送范围",
                SessionStore.writeKey(id: "demo-chat-4", profile: "otto"): "等待批准运行测试"
            ])
            model.botStore?.setNeedsInput("otto", .approval)
            model.sessionStore?.recordTurnFailure(profile: "herald", id: "demo-chat-2", details: "Request timed out")
        }

        let tabs = MainTabController(services: model) { [weak model] chat in
            model?.makeChatScreen(chat) ?? ChatViewController(session: chat)
        }
        window.rootViewController = AppRoot.make(tabs, window: window)
        if let mode = UserDefaults.standard.string(forKey: "InkBotDebugAppearance") {
            window.overrideUserInterfaceStyle = Theme.shared.style(for: mode == "dark" ? .dark : .light)
        }
        window.makeKeyAndVisible()

        #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "InkBotWorkspaceReview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                guard let context = MorePages.context, context.account.id == studioAccount.id else { return }
                let space = MoreWorkspace(context: context, kind: .files)
                let folder = MoreWorkspaceController(space: space, mode: .folder("/home/hermes/reports"))
                tabs.present(UINavigationController(rootViewController: folder), animated: false)
            }
        }
        #endif
        // Open Mac Studio's default Hermes chat on the right pane so the Mac demo opens populated.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            #if targetEnvironment(macCatalyst)
            if let defaultBot = model.bots.first(where: { $0.id == "default" }) {
                tabs.sessionsViewController.openChat(model: model.chat(for: defaultBot))
            }
            #endif
        }

        let snapDir = argument("-InkBotDemoAllGatewaysSnap")
        let postBase = argument("-InkBotDemoAllGatewaysPost")
        if snapDir != nil || postBase != nil {
            runSnapshotTour(window: window, tabs: tabs, model: model, secondHermesAccount: homeAccount,
                            outputDir: snapDir, postBase: postBase)
        }

        return tabs
    }

    private static func argument(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func makeProfile(name: String, displayName: String, role: String, pinned: Bool,
                                    sessionId: String, preview: String, lastActive: Double, messageCount: Int) -> JSONValue {
        let roles = ["Hermes": "通用助手 · 日常问答与事务处理", "Otto": "编程助手 · 代码开发与调试",
                     "Herald": "写作助手 · 文档与内容创作", "Wren": "调研助手 · 信息检索与分析",
                     "Ivy": "设计助手 · 视觉与创意", "Juno": "数据助手 · 统计与分析"]
        let role = UserDefaults.standard.bool(forKey: "InkBotListPreview") ? roles[displayName] ?? role : role
        return .object([
            "name": .string(name),
            "is_default": .bool(name == "default"),
            "display_name": .string(displayName),
            "description": .string(role),
            "model": .string("claude-sonnet-4-5"),
            "canonical_session": .object([
                "id": .string(sessionId),
                "title": .string(RosterRules.botChatTitle),
                "preview": .string(preview),
                "last_active": .number(lastActive),
                "message_count": .number(Double(messageCount)),
                "unread_message_count": UserDefaults.standard.bool(forKey: "InkBotUnreadBadgeQA")
                    && sessionId == "studio-otto-s1" ? .number(3) : .null,
            ]),
            "ui_meta": .object([
                "hermes-bots": .object([
                    "title": .string(displayName),
                    "description": .string(role),
                    "pinned": .bool(pinned),
                ]),
            ]),
        ])
    }

    private static func shoot(_ window: UIWindow, name: String, dir: URL?, postBase: String?) async {
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(window.screen.scale, 2)
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        guard let png = image.pngData() else { return }
        if let dir {
            try? png.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
        if let postBase, let url = URL(string: "\(postBase)/\(name)") {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("image/png", forHTTPHeaderField: "Content-Type")
            _ = try? await URLSession.shared.upload(for: req, from: png)
        }
    }

    private static func runSnapshotTour(window: UIWindow, tabs: MainTabController, model: AppModel,
                                        secondHermesAccount: GatewayAccount, outputDir: String?, postBase: String?) {
        let dir = outputDir.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }

        Task { @MainActor in
            #if targetEnvironment(macCatalyst)
            if ProcessInfo.processInfo.arguments.contains("-InkBotPaneTour") {
                window.windowScene?.requestGeometryUpdate(.Mac(systemFrame: CGRect(x: 40, y: 45, width: 1350, height: 820))) { _ in }
                try? await Task.sleep(for: .seconds(2))
                await shoot(window, name: "mac-01-workspace.png", dir: dir, postBase: nil)
                guard let split = tabs.split else { exit(2) }
                let actions: [(String, () -> Void)] = [
                    ("navigation", { split.toggleInkBotNavigation() }),
                    ("content", { split.toggleList() }),
                    ("restore", { split.toggleInkBotFocus() })
                ]
                for (name, toggle) in actions {
                    toggle()
                    try? await Task.sleep(for: .milliseconds(600))
                    await shoot(window, name: "mac-" + name + ".png", dir: dir, postBase: nil)
                }
                for (page, name) in [(InkBotTab.bots, "agents"), (.jobs, "tasks"), (.workspace, "library"), (.sessions, "sessions")] {
                    if let tab = tabs.controller(for: page) { tabs.inkBotPick(tab) }
                    try? await Task.sleep(for: .milliseconds(800))
                    await shoot(window, name: "mac-" + name + ".png", dir: dir, postBase: nil)
                }
                exit(0)
            }
            // 1. All Gateways Together (Mac sidebar + top workspace bar + Hermes chat)
            try? await Task.sleep(for: .milliseconds(1600))
            if let defaultBot = model.bots.first(where: { $0.id == "default" }) {
                tabs.sessionsViewController.openChat(model: model.chat(for: defaultBot))
            }
            try? await Task.sleep(for: .milliseconds(800))
            await shoot(window, name: "mac-01-all-gateways.png", dir: dir, postBase: postBase)

            // 2. Cross-gateway open: click Juno on Home Server -> zero-teardown promote + cross-gateway workspace tabs + Tools refresh
            model.focusGatewayForUnifiedOpen(accountId: secondHermesAccount.id, from: tabs) {
                if let juno = model.bots.first(where: { $0.id == "juno" }) {
                    tabs.sessionsViewController.openChat(model: model.chat(for: juno))
                }
            }
            try? await Task.sleep(for: .milliseconds(1400))
            await shoot(window, name: "mac-02-cross-gateway.png", dir: dir, postBase: postBase)

            // 3. Cross-gateway ⌘K Open Quickly showing bots from all gateways
            if let more = tabs.pages?.more {
                more.loadViewIfNeeded()
                if let search = more.quickSearch, let host = window.rootViewController {
                    MacOpenQuickly.present(from: host, search: search, ownTab: { kind, item in
                        MacOpenQuickly.openOnOwnTab(tabs, kind, item)
                    }, showMore: {})
                    try? await Task.sleep(for: .milliseconds(300))
                    MacOpenQuickly.debugSetQuery("hermes")
                }
            }
            try? await Task.sleep(for: .milliseconds(600))
            await shoot(window, name: "mac-03-open-quickly.png", dir: dir, postBase: postBase)
            window.rootViewController?.dismiss(animated: false)
            try? await Task.sleep(for: .milliseconds(300))

            // 4. Toggle All Gateways OFF -> clean single-gateway mode
            AllGatewaysMode.isOn = false
            try? await Task.sleep(for: .milliseconds(800))
            await shoot(window, name: "mac-04-single-gateway-off.png", dir: dir, postBase: postBase)
            exit(0)
            #else
            // 1. iOS unified Bots list (All Gateways Together)
            try? await Task.sleep(for: .milliseconds(1600))
            await shoot(window, name: "ios-01-all-gateways.png", dir: dir, postBase: postBase)

            // 2. Settings → Gateways showing the optional toggle
            SettingsScreens.presentGateways(from: tabs, services: model)
            try? await Task.sleep(for: .milliseconds(1600))
            await shoot(window, name: "ios-02-gateways-settings.png", dir: dir, postBase: postBase)
            tabs.dismiss(animated: false)
            try? await Task.sleep(for: .milliseconds(500))

            // 3. Toggle All Gateways OFF -> clean single-gateway Bots list
            AllGatewaysMode.isOn = false
            try? await Task.sleep(for: .milliseconds(800))
            await shoot(window, name: "ios-03-single-gateway-off.png", dir: dir, postBase: postBase)
            #endif
        }
    }
}

private struct DemoGatewayFixture: Sendable {
    let account: GatewayAccount
    let profiles: [JSONValue]
    let activeProfiles: Set<String>
    let transcripts: [String: [(role: String, text: String)]]
}

private nonisolated final class DemoMultiGatewayClient: GatewayClient, Sendable {
    private struct State: Sendable {
        var retryPDF = false
        #if targetEnvironment(simulator)
        var unreadDeliveries: Set<String> = ["demo-brief-run"]
        let inboxTime = Date().timeIntervalSince1970
        #endif
        var createdJobs: [JSONValue] = []
        var editedJobs: [String: JSONValue] = [:]
        var connection: ConnectionState = .ready
        var shutDown = false
        var events: [UUID: AsyncStream<GatewayEvent>.Continuation] = [:]
        var states: [UUID: AsyncStream<ConnectionState>.Continuation] = [:]
    }

    let account: GatewayAccount
    private let fixture: DemoGatewayFixture
    private let state = Mutex(State())

    init(fixture: DemoGatewayFixture) {
        self.account = fixture.account
        self.fixture = fixture
    }

    var connectionState: ConnectionState { state.withLock { $0.connection } }
    var isShutDown: Bool { state.withLock { $0.shutDown } }
    var latestReady: JSONValue? { ["heartbeat": true, "change_events": true] }

    func rest(_ method: String, _ path: String, query: [URLQueryItem], body: Data?) async throws -> Data {
        #if targetEnvironment(simulator)
        if UserDefaults.standard.bool(forKey: "InkBotDemoMissingTasksPlugin"), path == TasksAPI.base {
            throw HTTPError(status: 404, body: #"{"detail":"Plugin not found"}"#)
        }
        #endif
        if UserDefaults.standard.bool(forKey: "InkBotDemoSessions"), path.hasPrefix(AppPagesPath.cronBlueprints) {
            let catalog = [
                ("morning-brief", "Morning briefing", "08:00"),
                ("workday-start", "Workday start reminder", "09:00"),
                ("evening-winddown", "Evening wind-down", "20:00"),
                ("weekly-review", "Weekly review", "17:00")
            ]
            if method == "GET", path == AppPagesPath.cronBlueprints {
                if UserDefaults.standard.bool(forKey: "InkBotEmptyWorkReview") { return Data("[]".utf8) }
                return try JSONValue.array(catalog.map { key, name, clock in
                    ["key": .string(key), "title": .string(name),
                     "fields": [["name": "time", "type": "time", "default": .string(clock)]]]
                }).encoded()
            }
            if method == "POST", path == AppPagesPath.cronBlueprintsInstantiate, let body,
               let data = try? JSONDecoder().decode(JSONValue.self, from: body),
               let item = catalog.first(where: { $0.0 == data["blueprint"]?.string }),
               let time = data["values"]?["time"]?.string?.split(separator: ":"), time.count == 2 {
                let days = item.0 == "weekly-review" ? "5" : (item.0 == "workday-start" ? "1-5" : "*")
                let expr = "\(time[1]) \(time[0]) * * \(days)"
                let name = Blueprint(key: item.0, title: item.1, description: "", fields: []).displayTitle
                let job: JSONValue = ["id": .string("demo-" + UUID().uuidString), "name": .string(name),
                                      "profile": "default", "enabled": true,
                                      "schedule": ["kind": "cron", "expr": .string(expr)]]
                state.withLock { $0.createdJobs.append(job) }
                return try job.encoded()
            }
        }
        if method == "GET" || method == "PUT", UserDefaults.standard.bool(forKey: "InkBotDemoSessions"),
           path == AppPagesPath.cronJobs || path.hasPrefix(AppPagesPath.cronJobs + "/demo-") {
            let profile = query.first { $0.name == "profile" }?.value ?? "all"
            guard profile == "all" || profile == "default" else { return Data("[]".utf8) }
            let now = Date()
            let formatter = ISO8601DateFormatter()
            formatter.timeZone = .current
            func next(_ components: DateComponents) -> JSONValue {
                let date = Calendar.current.nextDate(after: now, matching: components, matchingPolicy: .nextTime)
                return date.map { .string(formatter.string(from: $0)) } ?? .null
            }
            let previous = now.addingTimeInterval(-3600)
            var jobs: [JSONValue] = [
                ["prompt": "整理项目最新进展、未完成事项和今天需要优先处理的工作，生成简短的中文晨报。",
                 "last_run_at": .string(formatter.string(from: previous)), "last_status": "ok",
                 "id": "demo-brief", "name": "整理项目晨报", "profile": "default", "enabled": true,
                 "schedule": ["kind": "cron", "expr": "0 9 * * *"],
                 "next_run_at": next(DateComponents(hour: 9, minute: 0))],
                ["prompt": "梳理本周设计反馈，按优先级列出修改建议。", "id": "demo-summary", "name": "汇总本周设计反馈", "profile": "default", "enabled": true,
                 "schedule": ["kind": "cron", "expr": "30 17 * * 5"],
                 "next_run_at": next(DateComponents(hour: 17, minute: 30, weekday: 6))]
            ]
            #if targetEnvironment(simulator)
            if UserDefaults.standard.bool(forKey: "InkBotWorkReview") {
                jobs.append(["id":"demo-paused", "name":"整理阅读清单", "profile":"default", "enabled":false,
                             "state":"paused", "schedule":["kind":"cron", "expr":"30 18 * * 1-5"]])
                jobs.append(["id":"demo-ended", "name":"提醒提交周报", "profile":"default", "enabled":false,
                             "state":"completed", "last_run_at":.string(formatter.string(from: previous)), "last_status":"ok"])
                jobs.append(["id":"demo-running", "name":"整理会议纪要", "profile":"default", "enabled":true,
                             "state":"running", "latest_execution":["status":"running","claimed_at":.string(formatter.string(from: now))],
                             "schedule":["kind":"cron", "expr":"0 10 * * *"]])
                jobs.append(["id":"demo-error", "name":"备份工作区", "profile":"default", "enabled":true,
                             "last_run_at":.string(formatter.string(from: previous)), "last_status":"error", "last_error":"Request timed out",
                             "schedule":["kind":"cron", "expr":"0 11 * * *"]])
                jobs.append(["id":"demo-today", "name":"今日项目摘要", "profile":"default", "enabled":true,
                             "next_run_at":.string(formatter.string(from: now.addingTimeInterval(600))),
                             "schedule":["kind":"cron", "expr":"0 15 * * *"]])
            }
            if UserDefaults.standard.bool(forKey: "InkBotLongTaskList") {
                for index in 1...24 {
                    let date = now.addingTimeInterval(Double(index) * 86400)
                    jobs.append(["id": .string("demo-daily-\(index)"), "name": .string("整理第 \(index) 期设计周报"),
                                 "profile": "default", "enabled": true,
                                 "schedule": ["kind": "cron", "expr": "0 10 * * *"],
                                 "next_run_at": .string(formatter.string(from: date))])
                }
            }
            #endif
            if UserDefaults.standard.bool(forKey: "InkBotEmptyWorkReview") { jobs.removeAll() }
            jobs += state.withLock { $0.createdJobs }
            let edited = state.withLock { $0.editedJobs }
            jobs = jobs.map { edited[$0["id"]?.string ?? ""] ?? $0 }
            if path == AppPagesPath.cronJob("demo-brief") + "/runs" {
                let run: JSONValue = ["id": "demo-brief-run", "profile": "default", "source": "cron",
                                      "title": "项目晨报", "message_count": 4, "started_at": .number(previous.timeIntervalSince1970),
                                      "last_active": .number(previous.timeIntervalSince1970)]
                return try JSONValue.array([run]).encoded()
            }
            if path == AppPagesPath.cronJobs { return try JSONValue.object(["jobs": .array(jobs)]).encoded() }
            if path.hasSuffix("/runs") { return Data("[]".utf8) }
            let id = String(path.split(separator: "/").last ?? "")
            let job = jobs.first { $0.object?["id"] == .string(id) }
            if method == "PUT", var values = job?.object, let body,
               let updates = try JSONDecoder().decode(JSONValue.self, from: body)["updates"]?.object {
                values.merge(updates) { _, new in new }
                if let expr = updates["schedule"]?.string {
                    values["schedule"] = ["kind": "cron", "expr": .string(expr)]
                    values.removeValue(forKey: "next_run_at")
                }
                let changed = JSONValue.object(values)
                state.withLock { $0.editedJobs[id] = changed }
                return try changed.encoded()
            }
            return try (job ?? .null).encoded()
        }
        // Exercise the Library's normal session index and MEDIA parser in the opt-in demo.
        if UserDefaults.standard.bool(forKey: "InkBotFileReview"),
           let file = query.first(where: { $0.name == "path" })?.value {
            if path == AppPagesPath.fsList, file.hasSuffix("reports") {
                let value: JSONValue = ["entries": [["path": "/home/hermes/reports/产品周报.md", "name": "产品周报.md", "isDirectory": false]]]
                return try value.encoded()
            }
            if path == AppPagesPath.fsStat {
                let size = file.hasSuffix(".xlsx") ? 20_000_000 : 128
                let value: JSONValue = ["path": .string(file), "size": .number(Double(size)), "stamp": "demo"]
                return try value.encoded()
            }
            if path == AppPagesPath.fsDownload {
                if file.hasSuffix(".xlsx") { try await Task.sleep(for: .seconds(12)) }
                if file.hasSuffix(".pdf") {
                    let retry = state.withLock { state in
                        defer { state.retryPDF = true }
                        return state.retryPDF
                    }
                    guard retry else { throw PagesMessageError(String(localized: "File unavailable")) }
                    return await MainActor.run {
                        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 460)).pdfData { page in
                            page.beginPage()
                            let title = "智能硬件行业调研"
                            title.draw(at: CGPoint(x: 30, y: 38), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 22)])
                            let line = "本轮访谈关注易用性、续航和设备连接体验。"
                            line.draw(at: CGPoint(x: 30, y: 88), withAttributes: [.font: InkBotFont.system(ofSize: 15)])
                        }
                    }
                }
                if file.hasSuffix(".zip") { return Data([80,75,5,6] + Array(repeating: 0, count: 18)) }
            }
        }
        if path == AppPagesPath.fsDownload, UserDefaults.standard.bool(forKey: "InkBotWorkReview"),
           query.contains(where: { $0.value?.hasSuffix("产品周报.md") == true }) {
            return Data("产品周报\n本周已整理六项用户建议，完成两轮设计评审。\n下周计划验证移动端资料检索流程。".utf8)
        }
        if method == "GET", UserDefaults.standard.bool(forKey: "InkBotDemoSessions"),
           path == AppPagesPath.profilesSessions || path == AppPagesPath.sessionMessages("demo-library") {
            if UserDefaults.standard.bool(forKey: "InkBotEmptyWorkReview") {
                return Data((path == AppPagesPath.profilesSessions ? "{\"sessions\":[]}" : "{\"messages\":[]}").utf8)
            }
            var files = ["产品周报.md", "智能硬件行业发展趋势与用户调研分析报告.pdf",
                         "十二月工作计划.xlsx", "设计评审纪要.docx", "会议提纲.txt", "测试进度.csv"]
            if UserDefaults.standard.bool(forKey: "InkBotFileReview") { files.insert("工作归档.zip", at: 3) }
            let now = Date().timeIntervalSince1970
            if path == AppPagesPath.profilesSessions {
                let profile = query.first { $0.name == "profile" }?.value ?? "all"
                guard profile == "default" || profile == "all",
                      query.contains(where: { $0.name == "min_messages" && $0.value == "1" }),
                      query.contains(where: { $0.name == "archived" && $0.value == "exclude" }) else {
                    return Data("{}".utf8)
                }
                let listing: JSONValue = ["sessions": [[
                    "id": "demo-library", "profile": "default", "title": "工作资料",
                    "message_count": .number(Double(files.count)), "last_active": .number(now)
                ]]]
                return try listing.encoded()
            }
            let messages: [JSONValue] = files.enumerated().map { index, file in
                ["role": "assistant", "content": .string("MEDIA:/home/hermes/reports/\(file)"),
                 "timestamp": .number(now - Double(index * 60))]
            }
            let transcript: JSONValue = ["messages": .array(messages)]
            return try transcript.encoded()
        }
        // Opt-in screenshot fixture only. Use the normal sidebar decoder and the demo account's own roster.
        if path == AppPagesPath.profilesSessionsSidebar, UserDefaults.standard.bool(forKey: "InkBotDemoSessions") {
            let profiles = fixture.profiles.compactMap { $0["name"]?.string }
            let titles = [
                "产品周报", "智能硬件行业简报", "冬日山景", "今天的会议安排", "检查构建日志", "新版发布计划",
                "设计评审纪要", "用户反馈整理", "十二月工作计划", "交互文案校对", "竞品调研报告", "阅读清单",
                "首页体验改进", "多端窗口适配", "品牌插图方向", "分组命名建议", "移动端搜索体验", "测试进度",
                "整理需求清单", "设备连接说明", "资料库分类", "知识库检索", "更新帮助文档", "下周工作安排"
            ]
            var rows: [JSONValue] = []
            let now = Date().timeIntervalSince1970
            let summaries = ["已汇总本周产品数据", "已整理行业动态", "已生成 3 张图片", "下午 3 点有一场产品评审",
                             "正在核对测试结果", "已整理 6 个发布节点", "已汇总 8 条修改建议", "已整理反馈清单"]
            let transcript = UserDefaults.standard.bool(forKey: "InkBotConversationPreview")
            let count = UserDefaults.standard.bool(forKey: "InkBotShortList") ? 1 : titles.count
            for (index, title) in titles.prefix(count).enumerated() where !profiles.isEmpty {
                let profile = profiles[index % profiles.count]
                let delta = (index / 6) * 86400 + (index % 6 + 1) * 900
                rows.append([
                    "id": .string(transcript ? "demo-thread-\(index)" : "demo-chat-\(index)"), "profile": .string(profile), "title": .string(title),
                    "message_count": 4, "last_active": .number(now - Double(delta)),
                    "preview": index < summaries.count ? .string(summaries[index]) : .null,
                    "source": "cli", "unread": .bool(index == 1),
                    "unread_message_count": UserDefaults.standard.bool(forKey: "InkBotUnreadBadgeQA")
                        && index == 1 ? .number(12) : .null
                ])
            }
            let sidebar: JSONValue = ["recents": ["sessions": .array(rows)], "cron": ["sessions": []],
                                      "messaging": ["sessions": []]]
            return try sidebar.encoded()
        }
        let conversation = UserDefaults.standard.bool(forKey: "InkBotConversationPreview")
            && [AppPagesPath.sessionMessages("demo-thread-0"), AppPagesPath.sessionMessages("demo-thread-1")].contains(path)
        let delivery = path == AppPagesPath.sessionMessages("demo-brief-run") || path == AppPagesPath.sessionMessages("demo-summary-run")
        if conversation || delivery || (path.contains(AppPagesPath.sessionsPrefix) && path.hasSuffix("/history")) {
            let comps = path.split(separator: "/")
            if let idx = comps.firstIndex(of: "sessions"), idx + 1 < comps.count {
                let sid = String(comps[idx + 1])
                let rows = historyRows(for: sid)
                let obj: [String: Any] = ["messages": rows, "count": rows.count, "has_more": false]
                if let data = try? JSONSerialization.data(withJSONObject: obj) { return data }
            }
        }
        return Data("{}".utf8)
    }

    func call(_ method: String, _ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        switch method {
        #if targetEnvironment(simulator)
        case AppPagesMethod.inboxList where UserDefaults.standard.bool(forKey: "InkBotDemoInbox"):
            guard (params["profile"]?.string ?? "default") == "default" else { return ["items": []] }
            return state.withLock { snapshot -> JSONValue in
                let first: JSONValue = [
                    "session_id": "demo-brief-run", "job_id": "demo-brief", "job_name": "整理项目晨报",
                    "delivered_at": .number(snapshot.inboxTime - 600), "preview": "今天优先确认设计稿，再安排版本验收。",
                    "unread": .bool(snapshot.unreadDeliveries.contains("demo-brief-run"))
                ]
                let second: JSONValue = [
                    "session_id": "demo-summary-run", "job_id": "demo-summary", "job_name": "汇总本周设计反馈",
                    "delivered_at": .number(snapshot.inboxTime - 86_400), "preview": "共收到 12 条反馈，其中 5 条与搜索相关。",
                    "unread": .bool(snapshot.unreadDeliveries.contains("demo-summary-run"))
                ]
                return ["items": .array([first, second])]
            }
        case AppPagesMethod.inboxRead where UserDefaults.standard.bool(forKey: "InkBotDemoInbox"):
            let session = params["session_id"]?.string ?? ""
            let read = params["read"]?.bool ?? true
            state.withLock { snapshot -> Void in
                if read { snapshot.unreadDeliveries.remove(session) }
                else { snapshot.unreadDeliveries.insert(session) }
            }
            return ["session_id": .string(session), "unread": .bool(!read)]
        #endif
        case "profiles.list":
            return .object(["profiles": .array(fixture.profiles)])
        case "session.active_list":
            let rows: [JSONValue] = fixture.activeProfiles.map { profile in
                .object([
                    "session_id": .string("rt-\(account.id)-\(profile)"),
                    "profile": .string(profile),
                    "running": .bool(true),
                    "waiting": .bool(false),
                ])
            }
            return .object(["sessions": .array(rows)])
        case "session.list":
            return .object(["sessions": .array([])])
        case "session.resume":
            let sid = params["session_id"]?.string ?? ""
            let profile = params["profile"]?.string ?? "default"
            return .object([
                "session_id": .string("rt-\(sid.isEmpty ? profile : sid)"),
                "stored_session_id": .string(sid),
                "profile": .string(profile),
                "running": .bool(fixture.activeProfiles.contains(profile)),
                "messages": .array(historyJSONValues(for: sid)),
                "info": .object([
                    "model": .string("claude-sonnet-4-5"),
                    "profile": .string(profile),
                ]),
            ])
        case "session.history":
            let sid = params["session_id"]?.string ?? ""
            let msgs = historyJSONValues(for: sid)
            return .object(["count": .number(Double(msgs.count)), "messages": .array(msgs)])
        default:
            return .object([:])
        }
    }

    private func demoTranscript(_ sessionId: String) -> [(role: String, text: String)] {
        if UserDefaults.standard.bool(forKey: "InkBotConversationPreview") {
            if sessionId == "demo-thread-0" {
                if UserDefaults.standard.bool(forKey: "InkBotWidthTest") {
                    return [("user", "这周的产品数据怎么样？"),
                            ("assistant", "本周新增 1,280 位用户，比上周增长了 12%。主要增长来自朋友推荐。"),
                            ("user", "按来源拆开看看。"),
                            ("assistant", """
                            朋友推荐带来了近一半的新用户，搜索的增速最快。

                            | 用户来源 | 新增人数 | 环比增长 | 占比 |
                            |---|---:|---:|---:|
                            | 朋友推荐 | 612 | 14% | 48% |
                            | 搜索 | 408 | 18% | 32% |
                            | 其他 | 260 | 1% | 20% |
                            """)]
                }
                return [("user", "这周的产品数据怎么样？"),
                        ("assistant", "本周新增 1,280 位用户，比上周多了 12%。其中，近一半来自朋友推荐。"),
                        ("user", "整理成一份简短的周报，加上周五的测试。"),
                        ("assistant", "**产品周报**\n\n- 新增用户 1,280 人，增长 12%\n- 次日留存率 42%，提高 3 个百分点\n- 收到 36 条反馈，主要涉及搜索\n\n**下周计划**\n\n优化会话搜索。周五邀请 5 位用户试用新版，记录找到目标文件所需的时间。")]
            }
            if sessionId == "demo-thread-1" { return [("user", "只保留与移动端有关的动态。")] }
        }
        if sessionId == "demo-summary-run" {
            return [("user", "汇总本周设计反馈。"),
                    ("assistant", "共收到 12 条反馈，其中 5 条与搜索相关。\n\n建议优先改善搜索结果排序。")]
        }
        return sessionId == "demo-brief-run" ? [
            ("user", "整理项目最新进展。"),
            ("assistant", "今天优先确认设计稿，再安排版本验收。\n\n## 项目进展\n\n- 首页交互稿已更新\n- 反馈清单已整理\n\n## 今日安排\n\n**10:00** 设计评审\n\n**15:00** 版本验收"),
            ("user", "会议谁来主持？"), ("assistant", "主持人待确认。")
        ] : fixture.transcripts[sessionId] ?? [("assistant", "Connected to \(account.label).")]
    }

    private func historyRows(for sessionId: String) -> [[String: Any]] {
        if UserDefaults.standard.bool(forKey: "InkBotFileReview"), sessionId.hasSuffix("demo-library") {
            return [["id": 1, "role": "assistant", "content": "MEDIA:/home/hermes/reports/产品周报.md"]]
        }
        let pairs = demoTranscript(sessionId)
        let base = Date().timeIntervalSince1970 - Double(pairs.count * 60)
        return pairs.enumerated().map { idx, item in
            [
                "id": idx + 1,
                "role": item.role,
                "content": item.text,
                "timestamp": base + Double(idx * 45),
            ]
        }
    }

    private func historyJSONValues(for sessionId: String) -> [JSONValue] {
        if UserDefaults.standard.bool(forKey: "InkBotFileReview"), sessionId.hasSuffix("demo-library") {
            return [["id": 1, "role": "assistant", "content": "MEDIA:/home/hermes/reports/产品周报.md"]]
        }
        let pairs = demoTranscript(sessionId)
        let base = Date().timeIntervalSince1970 - Double(pairs.count * 60)
        return pairs.enumerated().map { idx, item in
            .object([
                "id": .number(Double(idx + 1)),
                "role": .string(item.role),
                "content": .string(item.text),
                "timestamp": .number(base + Double(idx * 45)),
            ])
        }
    }

    func events() -> AsyncStream<GatewayEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            state.withLock { $0.events[id] = continuation }
            continuation.onTermination = { [weak self] _ in
                _ = self?.state.withLock { $0.events.removeValue(forKey: id) }
            }
        }
    }

    func connectionStates() -> AsyncStream<ConnectionState> {
        let id = UUID()
        let current = connectionState
        return AsyncStream { continuation in
            state.withLock { $0.states[id] = continuation }
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in
                _ = self?.state.withLock { $0.states.removeValue(forKey: id) }
            }
        }
    }

    func appDidBecomeActive() {}
    func appDidEnterBackground() {}
    func setPowerSaving(_ saving: Bool) {}
    func reconnectNow() {}
    func shutdown() {
        let (events, states) = state.withLock { s -> ([AsyncStream<GatewayEvent>.Continuation], [AsyncStream<ConnectionState>.Continuation]) in
            s.shutDown = true
            let e = Array(s.events.values); s.events.removeAll()
            let st = Array(s.states.values); s.states.removeAll()
            return (e, st)
        }
        for c in events { c.finish() }
        for c in states { c.finish() }
    }
}
#endif
