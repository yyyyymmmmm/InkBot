import SwiftUI
import CryptoKit
import UserNotifications

// Keep a single mutation in flight across split panes and navigation changes.
@MainActor @Observable private final class ExtensionTransfer {
    static let shared = ExtensionTransfer()
    var scope: String?
    var operation = ""
    var step = ""
    var completed: UUID?
    func end() {
        scope = nil
        operation = ""
        step = ""
        completed = UUID()
    }
}

@MainActor enum InkBotExtensionNotice {
    static func installed(_ result: PluginResult, found: Bool) {
        if !found { send("已收到安装回执，请重新核对插件列表", success: false) }
        else if result.needsRestart { send("插件已安装，重启服务后生效", success: true) }
        else if !result.missingEnv.isEmpty { send("插件已安装，还需补充配置", success: true) }
        else { send("插件已安装", success: true) }
    }

    static func send(_ text: String, success: Bool) {
        if UIApplication.shared.applicationState == .active {
            Haptics.play(success ? .success : .error)
            InkBotToast.show(text, symbol: success ? "checkmark.circle" : "exclamationmark.circle",
                         in: InkBotToast.frontController(), identifier: "inkbot.extension.result")
            return
        }
        // Never ask for permission during setup or put account data on the lock screen.
        Task {
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return }
            let content = UNMutableNotificationContent()
            content.title = "InkBot · 扩展与更新"
            content.body = text
            try? await center.add(UNNotificationRequest(identifier: "inkbot.extension." + UUID().uuidString,
                                                        content: content, trigger: nil))
        }
    }
}

nonisolated private struct KitRecord: Codable {
    let date: Date
    let operation: String
    let count: Int
    let acknowledged: Bool
    var outcome: String?
}


/// The package is owned by the gateway. Never send personal prompt files to the catalog.
nonisolated struct KitEntry: Codable, Identifiable, Hashable {
    let id, title, category, state, detail: String
    var canRestore: Bool?
    var version, installedVersion, sha256: String?
    var token, warning, installedSha256, restoreSha256: String?
    var installable: Bool {
        category == "skill" && (["missing", "update"].contains(state) || (state == "modified" && token?.isEmpty == false))
    }
    var recommended: Bool { installable && warning == nil && state != "modified" }
    var custom: Bool { state == "modified" }
    func verified(after next: KitEntry, restore: Bool) -> Bool {
        guard id == next.id, next.state != "blocked" else { return false }
        if restore {
            if let restoreSha256 { return restoreSha256 == (next.installedSha256 ?? "") }
            return ["missing", "current", "update"].contains(next.state)
        }
        return next.state == "current" && (sha256 == nil || sha256 == next.installedSha256)
    }

    static func request(_ files: [KitEntry], restore: Bool) throws -> JSONValue {
        guard !files.isEmpty, Set(files.map(\.id)).count == files.count,
              files.allSatisfy({ $0.category == "skill" && (restore ? $0.canRestore == true : $0.installable) }) else {
            throw URLError(.badServerResponse)
        }
        var body: [String: JSONValue] = ["action": .string(restore ? "restore" : "install"),
                                         "ids": .array(files.map { .string($0.id) })]
        if files.contains(where: { $0.token != nil || $0.custom || $0.warning != nil }) {
            var tokens: [String: JSONValue] = [:]
            for file in files {
                guard let token = file.token, !token.isEmpty else { throw URLError(.badServerResponse) }
                tokens[file.id] = .string(token)
            }
            body["tokens"] = .object(tokens)
            if !restore { body["overwrite"] = .array(files.filter(\.custom).map { .string($0.id) }) }
        }
        return .object(body)
    }
}
nonisolated private struct KitInventory: Decodable {
    var items: [KitEntry]
    var profile: String
    var message: String?
    var packVersion: String?
    var promptIDs: [String]?
}
nonisolated private struct KitPreview: Decodable, Identifiable {
    let title, content: String
    var diff: String?
    var id: String { title }
}
private enum KitChange: Identifiable {
    case plugin(InkBotPluginDeployment.Item)
    case files([KitEntry], restore: Bool)
    var id: String { summary }
    var summary: String {
        switch self {
        case .plugin(let item): return item.summary
        case .files(let entries, let restore):
            let names = entries.map(\.title).joined(separator: "、")
            return names + "\n\n" + (restore
                ? "恢复到上一次部署前的状态。首次安装的技能将被移除。"
                : "只处理所列技能。覆盖前备份原文件。")
        }
    }
    var verb: String {
        switch self {
        case .plugin(let item): return item.action ?? "继续"
        case .files(let entries, let restore): return restore ? "恢复" : "部署 \(entries.count) 项"
        }
    }
}

@MainActor struct InkBotDeploymentView: View {
    let services: any AppServices
    let openPlugins: (String) -> Void
    let openMarket: (String) -> Void
    private let transfer = ExtensionTransfer.shared
    @State private var review: InkBotPluginDeployment.Review?
    @State private var accepting: InkBotPluginDeployment.Item?
    @State private var ownsTransfer = false
    @State private var visitedCatalog = false
    @State private var profile: String
    @State private var verifiedProfile: String?
    @State private var account: String?
    @State private var storeID: ObjectIdentifier?
    @State private var plugins: [InkBotPluginDeployment.Item] = []
    @State private var entries: [KitEntry] = []
    @State private var pending: KitChange?
    @State private var preview: KitPreview?
    @State private var reviewingSkills = false
    @State private var confirmedSkills: [KitEntry] = []
    @State private var prompt: KitEntry?
    @State private var packVersion: String?
    @State private var promptIDs: Set<String> = []
    @State private var history: [KitRecord] = []
    @State private var stage = ""
    @State private var result = ""
    @State private var pluginNotice = ""
    @State private var kitNotice = ""
    @State private var checked: Date?
    @State private var selected = Set<String>()
    @State private var filter = ""
    @State private var expanded: Set<String> = ["skill"]

    init(services: any AppServices, openPlugins: @escaping (String) -> Void, openMarket: @escaping (String) -> Void) {
        self.openPlugins = openPlugins
        self.openMarket = openMarket
        self.services = services
        _profile = State(initialValue: InkBotHeader.currentBot(in: services)?.id ?? "default")
        _account = State(initialValue: services.account?.id)
    }

    private var store: CapabilitiesStore? { (services as? SettingsServices)?.capabilities as? CapabilitiesStore }
    private var bots: [Bot] { services.bots.filter { !$0.hidden } }
    private var name: String { bots.first { $0.id == profile }?.name ?? profile }
    private var busy: Bool { !stage.isEmpty || (transfer.scope != nil && !ownsTransfer) }
    private var writable: Bool {
        !busy && !AddOnUpdate.shared.busy && account != nil && services.account?.id == account && services.connection == .ready
            && store?.readOnlyGateway == false && (services as? AppModel)?.isReadOnlyGateway != true
            && store.map(ObjectIdentifier.init) == storeID && bots.contains { $0.id == profile }
    }
    private let path = "/api/plugins/inkbot-bridge/deployment"
    private var query: [URLQueryItem] { [URLQueryItem(name: "profile", value: profile)] }
    private var chosen: [KitEntry] { entries.filter { selected.contains($0.id) && $0.installable } }

    private var eligible: [KitEntry] { entries.filter(\.installable) }
    private var recommended: Set<String> { Set(entries.filter(\.recommended).map(\.id)) }
    private var unmodified: Set<String> { Set(eligible.filter { !$0.custom }.map(\.id)) }
    private var pendingUpdates: Int {
        plugins.filter { $0.state == "update" }.count + entries.filter { $0.state == "update" }.count
    }
    private var incomplete: Bool {
        !pluginNotice.isEmpty || verifiedProfile != profile || plugins.contains { $0.state == "restart" || $0.state == "blocked"
            || ($0.installedVersion != nil && $0.releaseVersion == nil) }
    }
    private var availablePromptIDs: Set<String> {
        promptIDs.intersection(["SOUL.md", "SYSTEM_PROMPT.md", "AGENTS.md", "IDENTITY.md", "INBOX.md",
                                "MEMORY.md", "memory/people/INDEX.md", "memory/people/_template.md",
                                "memory/scenes/work.md", "deliverables/README.md"])
    }
    private func supportsPrompt(_ item: KitEntry) -> Bool {
        ["prompt", "memory"].contains(item.category) && availablePromptIDs.contains(item.id) && verifiedProfile == profile
    }
    // Keep only dates, operation kinds and counts. No account/profile names, paths, server text or prompt content.
    private var historyKey: String {
        let scope = Data(((account ?? "") + "\u{0}" + profile).utf8)
        return "inkbot.deployment." + Data(SHA256.hash(data: scope)).base64EncodedString()
    }
    private func readHistory() -> [KitRecord] {
        guard let data = UserDefaults.standard.data(forKey: historyKey) else { return [] }
        return (try? JSONDecoder().decode([KitRecord].self, from: data)) ?? []
    }
    private func record(_ change: KitChange, acknowledged: Bool, outcome: String) {
        let operation: String
        let count: Int
        switch change {
        case .plugin(let item):
            operation = item.title + " · " + change.verb
            count = 1
        case .files(let files, let restore):
            operation = restore ? "恢复技能" : "部署技能"
            count = files.count
        }
        record(operation: operation, count: count, acknowledged: acknowledged, outcome: outcome)
    }

    private func record(operation: String, count: Int, acknowledged: Bool, outcome: String) {
        history = Array(([KitRecord(date: Date(), operation: operation, count: count, acknowledged: acknowledged, outcome: outcome)] + readHistory()).prefix(20))
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    var body: some View {
        List {
            overview
            pluginSection
            if !kitNotice.isEmpty && verifiedProfile == nil {
                Section("技能与提示词") {
                    Text(kitNotice).font(Font.inkBot(.subheadline)).textSelection(.enabled)
                    if plugins.first(where: { $0.id == "inkbot-bridge" })?.action == nil { retry }
                }
            }
            if !entries.isEmpty {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.inkBotLabel2)
                        TextField("查找技能、模板或记忆", text: $filter)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !filter.isEmpty {
                            Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("清空搜索").buttonStyle(.borderless)
                        }
                    }
                    if filter.isEmpty && !recommended.isEmpty {
                        Button {
                            if recommended.isSubset(of: selected) { selected.subtract(recommended) }
                            else { selected.formUnion(recommended) }
                        } label: {
                            Label(recommended.isSubset(of: selected) ? "取消选择推荐项" : "选择推荐技能（\(recommended.count)）",
                                  systemImage: "checklist")
                        }.disabled(!writable)
                    }
                    if filter.isEmpty && unmodified.count > recommended.count {
                        Button {
                            if unmodified.isSubset(of: selected) { selected.subtract(unmodified) }
                            else { selected.formUnion(unmodified) }
                        } label: {
                            Label(unmodified.isSubset(of: selected) ? "取消选择未改动项" : "选择所有未改动技能（含依赖提醒）",
                                  systemImage: "checkmark.circle")
                        }.disabled(!writable)
                    }
                    if !filter.isEmpty && !"Hermes 原生记忆".localizedCaseInsensitiveContains(filter) && !entries.contains(where: { matches($0) }) {
                        ContentUnavailableView.search(text: filter)
                    }
                } header: {
                    HStack {
                        Text("技能与模板")
                        Spacer()
                        if let packVersion { Text(verbatim: packVersion).textCase(nil) }
                    }
                } footer: {
                    Text("点名称查看全文和差异。有个人改动的技能需逐项确认覆盖。模板可逐项合并、覆盖或恢复。")
                }
                group("skill", "技能", "square.grid.2x2")
                group("prompt", "提示词与身份", "text.alignleft")
                if let item = entries.first(where: { $0.id == "MEMORY.md" && supportsPrompt($0) }),
                   "Hermes 原生记忆".localizedCaseInsensitiveContains(filter) || filter.isEmpty ||
                    entries.contains(where: { $0.category == "memory" && matches($0) }) {
                    Section {
                        Button { prompt = item } label: {
                            Label("Hermes 原生记忆", systemImage: "book.closed")
                        }.disabled(busy)
                    } footer: {
                        Text("新增或修改一条记忆，新会话生效。")
                    }
                } else if availablePromptIDs.contains("MEMORY.md") == false && filter.isEmpty {
                    Section { Text("更新手机互联到 0.9.106 后可管理 Hermes 原生记忆。").font(Font.inkBot(.footnote)) }
                }
            }
            if !history.isEmpty { historySection }
        }
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar }
        .task {
            history = readHistory()
            if checked == nil || visitedCatalog { visitedCatalog = false; await refresh() }
        }
        .refreshable { await refresh() }
        .onChange(of: transfer.completed) { _, _ in
            guard !busy, review == nil, pending == nil, checked == nil else { return }
            history = readHistory()
            Task { await refresh() }
        }
        .sheet(item: $review, onDismiss: {
            guard let item = accepting else { return }
            accepting = nil
            Task { await apply(.plugin(item)) }
        }) { request in
            InkBotInstallReview(title: request.item.title, destination: (services.account?.label ?? "") + " · " + name,
                                report: request.report, summary: request.item.summary) {
                accepting = request.item
                review = nil
            }
        }
        .alert("确认\(pending?.verb ?? "操作")", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { change in
            Button("取消", role: .cancel) {}
            Button(change.verb) { Task { await apply(change) } }
        } message: { change in
            Text("\(services.account?.label ?? "") · \(name)\n\n\(change.summary)")
        }
        .sheet(item: $prompt, onDismiss: {
            if !busy { Task { await refresh() } }
        }) { item in
            InkBotPromptDeploymentView(services: services, profile: profile, templateID: item.id, title: item.category == "memory" ? "Hermes 原生记忆" : item.title) { operation, success in
                record(operation: operation, count: 1, acknowledged: success, outcome: success ? "已回读" : "待核实")
            }
        }
        .sheet(isPresented: $reviewingSkills, onDismiss: {
            let files = confirmedSkills
            confirmedSkills = []
            if !files.isEmpty { Task { await apply(.files(files, restore: false)) } }
        }) {
            SkillReview(files: chosen, destination: (services.account?.label ?? "") + " · " + name) { approved in
                confirmedSkills = approved
                reviewingSkills = false
            }
        }
        .sheet(item: $preview) { page in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let diff = page.diff, !diff.isEmpty {
                            Text("本地与新版差异").font(Font.inkBot(.headline))
                            Text(verbatim: diff).font(Font.inkBotMono(.footnote)).privacySensitive()
                            Divider()
                            Text("新版全文").font(Font.inkBot(.headline))
                        }
                        Text(verbatim: page.content).font(Font.inkBot(.body))
                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle(page.title).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { preview = nil } }
            }
        }
    }

    @ViewBuilder private var actionBar: some View {
        if busy || !chosen.isEmpty {
            HStack(spacing: 12) {
                if busy {
                    ProgressView()
                    VStack(alignment: .leading, spacing: 3) {
                        if transfer.scope == historyKey {
                            Text(transfer.operation).font(Font.inkBot(.subheadline, weight: .semibold))
                        }
                        Text(verbatim: !stage.isEmpty ? stage : (transfer.scope == historyKey ? transfer.step : "另一项扩展操作正在进行"))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).accessibilityAddTraits(.updatesFrequently)
                    }
                    Spacer(minLength: 0)
                } else {
                    Button("清空") { selected.removeAll() }
                    Spacer()
                    Button("核对已选的 \(chosen.count) 项") { reviewingSkills = true }
                        .buttonStyle(.borderedProminent).disabled(!writable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(.regularMaterial)
        }
    }

    private var overview: some View {
        Section {
            LabeledContent("网关", value: services.account?.label ?? "未连接").privacySensitive()
            Picker("智能体", selection: Binding(get: { profile }, set: { next in
                guard !busy, profile != next else { return }
                profile = next
                clear()
                history = readHistory()
                Task { await refresh() }
            })) {
                ForEach(bots, id: \.id) { bot in Text(bot.name).tag(bot.id) }
                if !bots.contains(where: { $0.id == profile }) { Text(profile).tag(profile) }
            }.disabled(busy)
            if checked != nil && !busy {
                LabeledContent("检查结果") {
                    Text(pendingUpdates > 0 ? "\(pendingUpdates) 项可更新" : (incomplete ? "部分待核实" : "未发现可用更新"))
                        .font(Font.inkBot(.subheadline, weight: .medium))
                }
            }
            if checked != nil && !busy && !writable && !AddOnUpdate.shared.busy {
                Label("当前连接或档案不可写，请检查网关和管理权限。", systemImage: "lock")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
            if !result.isEmpty { Text(result).font(Font.inkBot(.subheadline)).textSelection(.enabled) }
            Button { Task { await refresh() } } label: {
                Label(checked == nil && !result.isEmpty ? "重新检查" : "检查更新", systemImage: "arrow.clockwise")
            }.disabled(busy)
        } footer: {
            if AddOnUpdate.shared.busy { Text("正在更新其他插件，完成后可以继续部署。") }
            else if let checked { Text("上次检查结束 \(checked.formatted(date: .abbreviated, time: .shortened))") }
        }
    }

    private var historySection: some View {
        Section {
            DisclosureGroup {
                ForEach(history, id: \.date) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(row.operation + (row.count > 1 ? " · \(row.count) 项" : ""), value: row.outcome ?? (row.acknowledged ? "已收回执" : "待核实"))
                        Text(row.date.formatted(date: .abbreviated, time: .standard)).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                    }
                }
                Text("仅记录本机最近 20 次插件和技能操作。回执不代表服务已经生效。")
                    .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                Button("清空本机记录", role: .destructive) {
                    UserDefaults.standard.removeObject(forKey: historyKey)
                    history = []
                }.disabled(busy)
            } label: {
                Label("安装与更新记录", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private var retry: some View {
        Button { Task { await refresh() } } label: {
            Label("重新检查", systemImage: "arrow.clockwise")
        }.disabled(busy)
    }

    private var pluginSection: some View {
        Group {
            Section {
                Button { visitedCatalog = true; openMarket(profile) } label: {
                    Label("浏览插件市场", systemImage: "square.grid.2x2")
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.market")
                Button { visitedCatalog = true; openPlugins(profile) } label: {
                    Label("管理全部插件", systemImage: "puzzlepiece.extension")
                }.disabled(busy).accessibilityIdentifier("inkbot.deployment.installed")
            }
            firstParty
        }
    }

    private var firstParty: some View {
        Section {
            if !pluginNotice.isEmpty {
                Text(pluginNotice).foregroundStyle(Color.inkBotLabel2)
                retry
            }
            ForEach(plugins) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Image(systemName: Self.symbol(item.id)).font(Font.inkBot(.title3)).frame(width: 26).accessibilityHidden(true)
                        heading(item.title, item.state, category: "plugin")
                    }
                    Text(item.purpose).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    if !item.detail.isEmpty {
                        Text(item.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).textSelection(.enabled)
                    }
                    if let action = item.action {
                        Button(action) { Task { await prepare(item) } }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                            .disabled(!writable).accessibilityLabel(action + " " + item.title)
                            .accessibilityIdentifier("inkbot.extensions.action." + item.id)
                    }
                }.padding(.vertical, 3)
            }
            if !plugins.isEmpty && plugins.contains(where: { $0.state == "restart" }) { retry }
        } header: {
            HStack {
                Text("InkBot 插件")
                Spacer()
                if !plugins.isEmpty {
                    Text("已安装 \(plugins.filter { $0.installedVersion != nil }.count) · 已验证 \(plugins.filter { $0.state == "current" }.count)")
                }
            }
        } footer: {
            Text("使用技能和提示词只需手机互联。其他插件按需安装。")
        }
    }

    private static func symbol(_ id: String) -> String {
        switch id {
        case "inkbot-bridge": "link"
        case "inkbot-browser": "safari"
        case "inkbot-proactive": "bell"
        default: "desktopcomputer"
        }
    }

    private func heading(_ title: String, _ state: String, category: String) -> some View {
        let labels = ["missing": "未安装", "update": "有更新", "current": category == "plugin" ? "已验证" : "已安装",
                      "disabled": "未启用", "restart": "待复查", "modified": "已自定义", "blocked": "受限",
                      "readonly": "只读", "preview": "查看与管理"]
        return HStack(alignment: .firstTextBaseline) {
            Text(title).font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.leading)
            Spacer()
            Text(labels[state] ?? "待核实").font(Font.inkBot(.caption, weight: .medium))
                .foregroundStyle(state == "current" ? Color.inkBotGreen : state == "update" ? Color.inkBotTintText : Color.inkBotLabel2)
        }.contentShape(Rectangle())
    }

    private func matches(_ item: KitEntry) -> Bool {
        filter.isEmpty || item.title.localizedCaseInsensitiveContains(filter) || item.id.localizedCaseInsensitiveContains(filter)
    }

    private func categorySummary(_ items: [KitEntry]) -> String {
        if items.first?.category == "skill" {
            let installed = items.filter { $0.installedSha256 != nil || $0.installedVersion != nil || ["current", "update"].contains($0.state) }.count
            return "已安装 \(installed)/\(items.count)"
        }
        let previews = items.filter { supportsPrompt($0) }.count
        return previews == items.count ? "\(previews) 项可管理" : "\(previews) 项可管理 · 更新手机互联以管理其余 \(items.count - previews) 项"
    }

    @ViewBuilder private func group(_ key: String, _ title: String, _ icon: String) -> some View {
        let items = entries.filter { $0.category == key && matches($0) }
        if !items.isEmpty {
            Section {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(key) || !filter.isEmpty }, set: { show in
                    if show { expanded.insert(key) } else { expanded.remove(key) }
                })) {
                    ForEach(items) { item in entryRow(item) }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title)
                            Text(categorySummary(items)).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        }
                    } icon: { Image(systemName: icon) }
                }
            }
        }
    }

    private func entryRow(_ item: KitEntry) -> some View {
        let state = item.category == "skill" ? item.state : (supportsPrompt(item) ? "preview" : "readonly")
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard let origin = store, same(origin), ObjectIdentifier(origin) == storeID, verifiedProfile == profile else {
                    result = "连接已变化，请重新检查后再打开。"
                    return
                }
                if supportsPrompt(item) { prompt = item }
                else { Task { await open(item) } }
            } label: { heading(item.title, state, category: item.category) }
                .buttonStyle(.plain).disabled(busy)
            if let version = item.version {
                let label = item.installedVersion.map { $0 == version ? "版本 \($0)" : "\($0) → \(version)" } ?? "版本 \(version)"
                Text(label).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
            }
            if let warning = item.warning {
                Label(warning, systemImage: "exclamationmark.triangle").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
            if !supportsPrompt(item) { Text(item.detail).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
            HStack {
                if item.installable {
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        let on = selected.contains(item.id)
                        Label(on ? "已选择" : (item.custom ? "核对覆盖" : "选择部署"), systemImage: on ? "checkmark.circle.fill" : "circle")
                    }
                }
                if item.canRestore == true && item.category == "skill" {
                    Button("恢复上个版本") { pending = .files([item], restore: true) }
                }
            }.buttonStyle(.borderless).disabled(!writable)
        }.padding(.vertical, 4)
    }

    private func clear() {
        plugins = []; entries = []; selected = []; checked = nil; verifiedProfile = nil
        pluginNotice = ""; kitNotice = ""; result = ""; filter = ""
        pending = nil; preview = nil; prompt = nil; review = nil; accepting = nil; promptIDs = []; packVersion = nil
    }

    private func same(_ origin: CapabilitiesStore) -> Bool {
        store === origin && services.account?.id == account && account != nil
            && origin.client.account.id == account && services.connection == .ready
    }

    private func refresh(keeping message: String = "") async {
        guard !busy, !reviewingSkills, prompt == nil, preview == nil, review == nil, pending == nil else { return }
        guard let origin = store, same(origin) else {
            clear()
            result = "请确认网关已连接，切换账号后请重新打开此页。"
            return
        }
        let previousSelection = storeID == ObjectIdentifier(origin) && message.isEmpty ? selected : []
        storeID = ObjectIdentifier(origin)
        stage = ownsTransfer ? "正在核对安装状态" : "正在检查插件与更新"
        defer { stage = "" }
        result = message
        pluginNotice = ""; kitNotice = ""
        plugins = []; entries = []; selected.removeAll(); verifiedProfile = nil
        promptIDs = []; packVersion = nil
        let target = profile
        do {
            plugins = try await InkBotPluginDeployment(client: origin.client, profile: target).check()
        } catch { pluginNotice = "插件检查未完成。\(error.localizedDescription)" }
        guard same(origin), target == profile else { clear(); result = "连接已变化，请重新检查。"; return }
        let bridge = plugins.first { $0.id == "inkbot-bridge" }
        stage = "正在读取技能和提示词"
        do {
            let data = try await PagesREST.send(origin.client, "GET", path, query: query)
            let catalog = try JSONDecoder().decode(KitInventory.self, from: data)
            guard catalog.profile == target, Set(catalog.items.map(\.id)).count == catalog.items.count else {
                throw URLError(.cannotParseResponse)
            }
            verifiedProfile = catalog.profile
            packVersion = catalog.packVersion
            promptIDs = Set(catalog.promptIDs ?? [])
            entries = catalog.items.sorted { lhs, rhs in
                if lhs.installable != rhs.installable { return lhs.installable }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            selected = previousSelection.intersection(eligible.map(\.id))
            kitNotice = ""
        } catch let http as HTTPError where http.status == 404 {
            kitNotice = Self.bridgeHelp(bridge)
        } catch { kitNotice = "清单读取失败。\(PagesREST.reason(error))" }
        guard same(origin), target == profile else { clear(); result = "连接已变化，请重新检查。"; return }
        checked = Date()
    }

    private static func bridgeHelp(_ bridge: InkBotPluginDeployment.Item?) -> String {
        switch bridge?.state {
        case "missing": "安装并启用上方的手机互联后，即可查看技能和提示词。"
        case "disabled": "手机互联已安装。请点上方的「启用」，然后重新检查。"
        case "update": "手机互联需要更新。请更新到 0.9.106 或更高版本，再重启 Hermes 服务和控制面板。"
        case "blocked": bridge?.detail ?? "请核对旧插件是否仍在运行。"
        case nil: "无法核对手机互联。请检查连接和插件管理权限。"
        default: "手机互联已登记，但控制面板尚未提供技能和提示词。请检查主档案的手机互联版本与启用状态，重启 Hermes 网关和控制面板后再检查。"
        }
    }

    private func open(_ entry: KitEntry) async {
        guard !busy, let origin = store, same(origin), entries.contains(entry) else { return }
        stage = "正在读取\(entry.title)"
        defer { stage = "" }
        do {
            let data = try await PagesREST.send(origin.client, "GET", path,
                query: query + [URLQueryItem(name: "preview", value: entry.id)])
            guard same(origin) else { clear(); return }
            preview = try JSONDecoder().decode(KitPreview.self, from: data)
        } catch { result = "预览失败。\(PagesREST.reason(error))" }
    }

    private func prepare(_ item: InkBotPluginDeployment.Item) async {
        guard writable, let origin = store, same(origin), plugins.contains(item) else { return }
        stage = "正在核对来源和权限"
        defer { stage = "" }
        do {
            let ready = try await InkBotPluginDeployment(client: origin.client, profile: profile).prepare(item)
            guard same(origin) else { clear(); return }
            pending = .plugin(ready)
        } catch {
            result = PageStates.scrubbed(error.localizedDescription)
            InkBotExtensionNotice.send("未能核实插件来源，请查看详情", success: false)
        }
    }

    private func apply(_ change: KitChange) async {
        guard writable, let origin = store, same(origin), !AddOnUpdate.shared.busy else {
            result = "目标或更新状态已变化，请先重新检查。"; return
        }
        guard transfer.scope == nil, !PluginInstallState.running else {
            result = "已有插件正在安装，请稍候。"
            return
        }
        pending = nil
        PluginInstallState.running = true
        ownsTransfer = true
        transfer.scope = historyKey
        if case .plugin(let item) = change { transfer.operation = item.title }
        else { transfer.operation = change.verb }
        transfer.step = "正在提交"
        defer { PluginInstallState.running = false; transfer.end(); ownsTransfer = false }
        var message: String
        var acknowledged = false
        stage = "正在执行\(change.verb)"
        do {
            switch change {
            case .plugin(let item):
                message = try await InkBotPluginDeployment(client: origin.client, profile: profile, store: origin).perform(item) { step in
                    stage = step
                    transfer.step = step
                }
                if same(origin), item.id == "inkbot-bridge" { (services as? AppModel)?.refreshInkBotCards() }
            case .files(let files, let restore):
                guard verifiedProfile == profile, !files.isEmpty, files.allSatisfy({ entries.contains($0) && (restore ? $0.canRestore == true : $0.installable) })
                else { stage = ""; result = "清单已变化，请重新选择。"; return }
                stage = restore ? "正在核验备份并恢复技能" : "正在备份原文件并部署技能"
                transfer.step = stage
                let payload = try KitEntry.request(files, restore: restore)
                let data = try await PagesREST.send(origin.client, "POST", path, query: query, json: payload, timeout: 120)
                let inventory = try JSONDecoder().decode(KitInventory.self, from: data)
                guard inventory.profile == profile else { throw URLError(.badServerResponse) }
                message = inventory.message ?? "已收到回执，以下为重新读取的状态。"
            }
            acknowledged = true
        } catch let request as InkBotPluginDeployment.Review {
            stage = ""
            guard same(origin) else { clear(); return }
            result = "Hermes 要求确认扫描结果。尚未安装。"
            review = request
            return
        } catch {
            let reason = error is HTTPError ? PagesREST.reason(error) : error.localizedDescription
            message = "未确认操作结果。\(reason) 请核对最新状态后再决定是否重试。"
        }
        stage = ""
        transfer.step = "正在回读结果"
        guard same(origin) else { clear(); result = "连接已变化，操作结果待核实。"; return }
        await refresh(keeping: message)
        guard same(origin) else { return }
        let outcome: String
        let notification: String
        var success = false
        switch change {
        case .plugin(let item):
            let state = plugins.first { $0.id == item.id }?.state
            if acknowledged && state == "current" && (item.id != "inkbot-bridge" || verifiedProfile == profile) {
                outcome = "已验证"
                notification = item.title + " 已就绪"
                success = true
                result = notification
            } else if !acknowledged && state == "missing" {
                outcome = "未安装"
                notification = item.title + " 未安装，请查看原因"
            } else if acknowledged && state == "blocked" {
                outcome = "待配置"
                notification = item.title + " 已安装，还需设置"
            } else if acknowledged && state == "disabled" {
                outcome = "待启用"
                notification = item.title + " 已安装，待启用"
            } else if acknowledged && state == "restart" {
                outcome = "待复查"
                notification = item.title + " 需要重启或复查"
            } else {
                outcome = "待核实"
                notification = item.title + " 未确认就绪，请查看详情"
            }
        case .files(let files, let restoring):
            success = acknowledged && verifiedProfile == profile && files.allSatisfy { file in
                guard let entry = entries.first(where: { $0.id == file.id }) else { return false }
                return file.verified(after: entry, restore: restoring)
            }
            outcome = success ? "已回读" : "待核实"
            notification = success ? (restoring ? "技能已恢复" : "技能已部署") : "技能变更待核实"
        }
        record(change, acknowledged: acknowledged, outcome: outcome)
        InkBotExtensionNotice.send(notification, success: success)
    }
}

@MainActor private struct InkBotInstallReview: View {
    let title: String
    let destination: String
    let report: String
    let summary: String
    let accept: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Hermes 要求额外确认", systemImage: "exclamationmark.shield")
                        .font(Font.inkBot(.headline))
                    Text("插件尚未安装。请先核对来源和扫描报告。继续安装会允许此插件在服务器运行。")
                    LabeledContent("插件", value: title)
                    LabeledContent("安装到", value: destination).privacySensitive()
                }
                Section("安装来源与权限") {
                    Text(verbatim: summary).font(Font.inkBot(.subheadline)).textSelection(.enabled)
                }
                Section("Hermes 扫描报告") {
                    Text(verbatim: report).font(Font.inkBotMono(.footnote)).textSelection(.enabled)
                }
                Section {
                    Button("接受本次风险并安装", role: .destructive, action: accept)
                        .accessibilityIdentifier("inkbot.extensions.acceptCaution")
                } footer: {
                    Text("只接受本次检查的版本。来源、档案或安装状态变化时会停止。")
                }
            }
            .inkBotGroupedPage()
            .navigationTitle("核对安装风险").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
    }
}


@MainActor private struct SkillReview: View {
    let files: [KitEntry]
    let destination: String
    let confirm: ([KitEntry]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var replacements = Set<String>()
    private var approved: [KitEntry] { files.filter { !$0.custom || replacements.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("安装到", value: destination).privacySensitive()
                    LabeledContent("将部署", value: "\(approved.count) 项")
                } footer: {
                    Text("部署前会备份原文件。技能不会自动获得第三方授权，也不会自动开启设备权限。")
                }
                let custom = files.filter(\.custom)
                if !custom.isEmpty {
                    Section {
                        ForEach(custom) { file in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(file.title).font(Font.inkBot(.headline))
                                if let warning = file.warning { Text(warning).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
                                InkBotSegmentedPicker(file.title, options: [("保留我的", false), ("备份并覆盖", true)],
                                                  selection: Binding(get: { replacements.contains(file.id) }, set: { replace in
                                                      if replace { replacements.insert(file.id) } else { replacements.remove(file.id) }
                                                  }))
                            }
                        }
                    } header: { Text("检测到个人改动") } footer: {
                        Text("覆盖会替换整个技能目录，包括自行添加的文件。返回列表点技能名称可查看差异。")
                    }
                }
                let regular = files.filter { !$0.custom }
                if !regular.isEmpty {
                    Section("安装与更新") {
                        ForEach(regular) { file in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(file.title)
                                if let warning = file.warning {
                                    Label(warning, systemImage: "exclamationmark.triangle").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                                }
                            }
                        }
                    }
                }
            }
            .inkBotGroupedPage()
            .navigationTitle("核对部署").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(replacements.isEmpty ? "部署 \(approved.count) 项" : "部署 \(approved.count) 项，含覆盖 \(replacements.count) 项") {
                    confirm(approved)
                }.buttonStyle(.borderedProminent).disabled(approved.isEmpty).padding()
                    .frame(maxWidth: .infinity).background(.regularMaterial)
            }
        }
    }
}
