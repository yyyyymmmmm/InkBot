import SwiftUI
import CryptoKit

nonisolated private struct KitRecord: Codable {
    let date: Date
    let operation: String
    let count: Int
    let acknowledged: Bool
}


/// The package is owned by the gateway. Never send personal prompt files to the catalog.
nonisolated private struct KitEntry: Codable, Identifiable, Hashable {
    let id, title, category, state, detail: String
    var canRestore: Bool?
    var version, installedVersion, sha256: String?
    var installable: Bool { category == "skill" && ["missing", "update"].contains(state) }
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
                : "只处理所列技能。保留已有自定义文件，不修改身份、记忆或定时任务。")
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
    @State private var profile: String
    @State private var verifiedProfile: String?
    @State private var account: String?
    @State private var storeID: ObjectIdentifier?
    @State private var plugins: [InkBotPluginDeployment.Item] = []
    @State private var entries: [KitEntry] = []
    @State private var pending: KitChange?
    @State private var preview: KitPreview?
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

    init(services: any AppServices) {
        self.services = services
        _profile = State(initialValue: InkBotHeader.currentBot(in: services)?.id ?? "default")
        _account = State(initialValue: services.account?.id)
    }

    private var store: CapabilitiesStore? { (services as? SettingsServices)?.capabilities as? CapabilitiesStore }
    private var bots: [Bot] { services.bots.filter { !$0.hidden } }
    private var name: String { bots.first { $0.id == profile }?.name ?? profile }
    private var busy: Bool { !stage.isEmpty }
    private var writable: Bool {
        !busy && !AddOnUpdate.shared.busy && account != nil && services.account?.id == account && services.connection == .ready
            && store?.readOnlyGateway == false && (services as? AppModel)?.isReadOnlyGateway != true
            && store.map(ObjectIdentifier.init) == storeID && bots.contains { $0.id == profile }
    }
    private let path = "/api/plugins/inkbot-bridge/deployment"
    private var query: [URLQueryItem] { [URLQueryItem(name: "profile", value: profile)] }
    private var chosen: [KitEntry] { entries.filter { selected.contains($0.id) && $0.installable } }

    private var eligible: [KitEntry] { entries.filter(\.installable) }
    private var pendingUpdates: Int {
        plugins.filter { $0.state == "update" }.count + entries.filter { $0.state == "update" }.count
    }
    private var incomplete: Bool {
        !pluginNotice.isEmpty || verifiedProfile != profile || plugins.contains { $0.state == "restart" || $0.state == "blocked"
            || ($0.installedVersion != nil && $0.releaseVersion == nil) }
    }
    private var availablePromptIDs: Set<String> {
        promptIDs.intersection(["SOUL.md", "SYSTEM_PROMPT.md", "AGENTS.md"])
    }
    private func supportsPrompt(_ item: KitEntry) -> Bool {
        item.category == "prompt" && availablePromptIDs.contains(item.id) && verifiedProfile == profile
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
    private func record(_ change: KitChange, acknowledged: Bool) {
        let operation: String
        let count: Int
        switch change {
        case .plugin:
            operation = "插件变更"
            count = 1
        case .files(let files, let restore):
            operation = restore ? "恢复技能" : "部署技能"
            count = files.count
        }
        history = Array(([KitRecord(date: Date(), operation: operation, count: count, acknowledged: acknowledged)] + readHistory()).prefix(20))
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    var body: some View {
        List {
            overview
            if !history.isEmpty { historySection }
            pluginSection
            if !kitNotice.isEmpty {
                Section("部署清单") {
                    Text(kitNotice).font(.subheadline).textSelection(.enabled)
                    if verifiedProfile == nil { retry }
                }
            }
            if !entries.isEmpty {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("查找技能或模板", text: $filter)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !filter.isEmpty {
                            Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("清空搜索").buttonStyle(.borderless)
                        }
                    }
                    if filter.isEmpty && !eligible.isEmpty {
                        Button {
                            if chosen.count == eligible.count { selected = [] }
                            else { selected = Set(eligible.map(\.id)) }
                        } label: {
                            Label(chosen.count == eligible.count ? "取消全选" : "选择全部可部署技能（\(eligible.count)）",
                                  systemImage: "checklist")
                        }.disabled(!writable)
                    }
                    if !filter.isEmpty && !entries.contains(where: { matches($0) }) {
                        ContentUnavailableView.search(text: filter)
                    }
                } header: {
                    HStack {
                        Text("技能与模板")
                        Spacer()
                        if let packVersion { Text(verbatim: packVersion).textCase(nil) }
                    }
                } footer: {
                    Text("点名称预览。批量部署只处理所选技能，保留已有自定义内容。")
                }
                group("skill", "技能", "square.grid.2x2")
                group("prompt", "提示词与身份", "text.alignleft")
                group("memory", "记忆模板", "book.closed")
            }
        }
        .inkBotSettingsList(settingsPage: true)
        .safeAreaInset(edge: .bottom) { actionBar }
        .task {
            history = readHistory()
            if checked == nil { await refresh() }
        }
        .refreshable { await refresh() }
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
            InkBotPromptDeploymentView(services: services, profile: profile, templateID: item.id, title: item.title)
        }
        .sheet(item: $preview) { page in
            NavigationStack {
                ScrollView {
                    Text(verbatim: page.content).font(.body).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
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
                    Text(stage).font(.subheadline).accessibilityAddTraits(.updatesFrequently)
                } else {
                    Button("清空") { selected.removeAll() }
                    Spacer()
                    Button("部署已选的 \(chosen.count) 项") { pending = .files(chosen, restore: false) }
                        .buttonStyle(.borderedProminent).disabled(!writable)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(.regularMaterial)
        }
    }

    private var overview: some View {
        Section {
            LabeledContent("网关", value: services.account?.label ?? "未连接")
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
                        .font(.subheadline.weight(.medium))
                }
            }
            if checked != nil && !busy && !writable && !AddOnUpdate.shared.busy {
                Label("当前连接或档案不可写，请检查网关和管理权限。", systemImage: "lock")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !result.isEmpty { Text(result).font(.subheadline).textSelection(.enabled) }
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
                        LabeledContent("\(row.operation) · \(row.count) 项", value: row.acknowledged ? "已收回执" : "待核实")
                        Text(row.date.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("仅记录本机最近 20 次插件和技能操作。回执不代表服务已经生效。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("清空本机记录", role: .destructive) {
                    UserDefaults.standard.removeObject(forKey: historyKey)
                    history = []
                }.disabled(busy)
            } label: {
                Label("部署记录", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private var retry: some View {
        Button { Task { await refresh() } } label: {
            Label("重新检查", systemImage: "arrow.clockwise")
        }.disabled(busy)
    }

    private var pluginSection: some View {
        Section {
            if !pluginNotice.isEmpty {
                Text(pluginNotice).foregroundStyle(.secondary)
                retry
            }
            ForEach(plugins) { item in
                VStack(alignment: .leading, spacing: 6) {
                    heading(item.title, item.state, category: "plugin")
                    Text(item.detail).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    if let action = item.action {
                        Button(action) { Task { await prepare(item) } }
                            .buttonStyle(.borderless).disabled(!writable)
                    }
                }.padding(.vertical, 3)
            }
            if !plugins.isEmpty && plugins.contains(where: { $0.state == "restart" }) { retry }
        } header: {
            HStack {
                Text("网关插件")
                Spacer()
                if !plugins.isEmpty {
                    Text("已安装 \(plugins.filter { $0.installedVersion != nil }.count) · 已验证 \(plugins.filter { $0.state == "current" }.count)")
                }
            }
        } footer: {
            Text("已验证表示服务检查通过。设备权限与会话工具需另行核实。")
        }
    }

    private func heading(_ title: String, _ state: String, category: String) -> some View {
        let labels = ["missing": "未安装", "update": "有更新", "current": category == "plugin" ? "已验证" : "已安装",
                      "disabled": "未启用", "restart": "待复查", "modified": "已自定义", "blocked": "受限",
                      "readonly": "只读", "preview": "预览"]
        return HStack(alignment: .firstTextBaseline) {
            Text(title).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading)
            Spacer()
            Text(labels[state] ?? "待核实").font(.caption.weight(.medium))
                .foregroundStyle(state == "current" ? Color.green : state == "update" ? Color.accentColor : Color.secondary)
        }.contentShape(Rectangle())
    }

    private func matches(_ item: KitEntry) -> Bool {
        filter.isEmpty || item.title.localizedCaseInsensitiveContains(filter) || item.id.localizedCaseInsensitiveContains(filter)
    }

    private func categorySummary(_ items: [KitEntry]) -> String {
        if items.first?.category == "skill" {
            let installed = items.filter { $0.installedVersion != nil || ["current", "update"].contains($0.state) }.count
            return "已安装 \(installed)/\(items.count)"
        }
        let previews = items.filter { supportsPrompt($0) }.count
        return previews > 0 ? "\(previews) 项可预览并核对 · \(items.count - previews) 项只读" : "\(items.count) 项只读"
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
                            Text(categorySummary(items)).font(.caption).foregroundStyle(.secondary)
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
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            if !supportsPrompt(item) { Text(item.detail).font(.footnote).foregroundStyle(.secondary) }
            HStack {
                if item.installable {
                    Button {
                        if !selected.insert(item.id).inserted { selected.remove(item.id) }
                    } label: {
                        let on = selected.contains(item.id)
                        Label(on ? "已选择" : "选择部署", systemImage: on ? "checkmark.circle.fill" : "circle")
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
        pending = nil; preview = nil; prompt = nil; promptIDs = []; packVersion = nil
    }

    private func same(_ origin: CapabilitiesStore) -> Bool {
        store === origin && services.account?.id == account && account != nil
            && origin.client.account.id == account && services.connection == .ready
    }

    private func refresh(keeping message: String = "") async {
        guard !busy, prompt == nil, preview == nil else { return }
        guard let origin = store, same(origin) else {
            clear()
            result = "请确认网关已连接，切换账号后请重新打开此页。"
            return
        }
        let previousSelection = storeID == ObjectIdentifier(origin) && message.isEmpty ? selected : []
        storeID = ObjectIdentifier(origin)
        stage = "1/2 · 正在核对插件版本和运行状态"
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
        stage = "2/2 · 正在核对技能、模板与本地改动"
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
            kitNotice = catalog.message ?? ""
        } catch let http as HTTPError where http.status == 404 {
            kitNotice = "当前网关未提供部署清单。请检查 InkBot Bridge 是否支持扩展管理、已启用并已重启服务。"
        } catch { kitNotice = "清单读取失败。\(PagesREST.reason(error))" }
        guard same(origin), target == profile else { clear(); result = "连接已变化，请重新检查。"; return }
        checked = Date()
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
        } catch { result = error.localizedDescription }
    }

    private func apply(_ change: KitChange) async {
        guard writable, let origin = store, same(origin), !AddOnUpdate.shared.busy else {
            result = "目标或更新状态已变化，请先重新检查。"; return
        }
        var message: String
        var acknowledged = false
        stage = "正在执行\(change.verb)"
        do {
            switch change {
            case .plugin(let item):
                message = try await InkBotPluginDeployment(client: origin.client, profile: profile).perform(item)
                if same(origin), item.id == "inkbot-bridge" { (services as? AppModel)?.refreshInkBotCards() }
            case .files(let files, let restore):
                guard verifiedProfile == profile, !files.isEmpty, files.allSatisfy({ entries.contains($0) && (restore ? $0.canRestore == true : $0.installable) })
                else { stage = ""; result = "清单已变化，请重新选择。"; return }
                let payload: JSONValue = .object(["action": .string(restore ? "restore" : "install"),
                                                 "ids": .array(files.map { .string($0.id) })])
                let data = try await PagesREST.send(origin.client, "POST", path, query: query, json: payload, timeout: 120)
                let inventory = try JSONDecoder().decode(KitInventory.self, from: data)
                guard inventory.profile == profile else { throw URLError(.badServerResponse) }
                message = inventory.message ?? "已收到回执，以下为重新读取的状态。"
            }
            acknowledged = true
        } catch {
            let reason = error is HTTPError ? PagesREST.reason(error) : error.localizedDescription
            message = "未确认操作结果。\(reason) 请核对最新状态后再决定是否重试。"
        }
        record(change, acknowledged: acknowledged)
        stage = ""
        guard same(origin) else { clear(); result = "连接已变化，操作结果待核实。"; return }
        await refresh(keeping: message)
    }
}
