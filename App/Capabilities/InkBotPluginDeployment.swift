import Foundation

/// Read from the active profile on every check. A successful mutation acknowledges the
/// registry only. The next check independently tests the dashboard service.
@MainActor
struct InkBotPluginDeployment {
    let client: any GatewayClient
    let profile: String
    var store: CapabilitiesStore? = nil

    nonisolated struct Review: Error, Identifiable, Sendable {
        let item: Item
        let report: String
        var id: String { item.id }
    }

    // The RPC transport on Hermes 1.0.4 returns only the scanner's formatted
    // refusal. Require its complete header, exact source, and explicit verdict.
    nonisolated static func caution(_ message: String, id: String) -> Bool {
        guard ids.contains(id) else { return false }
        let lines = message.components(separatedBy: "\n")
        guard lines.count >= 3, lines[1].isEmpty,
              lines[0].range(of: #"^Security scan blocked plugin install: Requires confirmation \(caution verdict, [0-9]+ findings?\)$"#, options: .regularExpression) != nil,
              lines[2] == "Scan: " + id + " (" + source(id) + "/community)  Verdict: CAUTION",
              !message.uppercased().contains("VERDICT: DANGEROUS") else { return false }
        return true
    }

    nonisolated static func source(_ id: String) -> String {
        "https://github.com/yyyyymmmmm/hermes-plugins.git#InkBot/" + id
    }

    // Plain names and one purpose line each, in the system language. IDs stay as they are.
    private nonisolated static let catalog = [
        ("inkbot-bridge", String(localized: "Mobile Link"),
         String(localized: "Push notifications, lock-screen approvals, device data, tasks and goals, and skill deployment."), "push"),
        ("inkbot-browser", String(localized: "Browser"),
         String(localized: "Let your agent open web pages."), "browser"),
        ("inkbot-proactive", String(localized: "Proactive"),
         String(localized: "Your agent reaches out on its own, with scheduled reminders."), "proactive"),
        ("inkbot-screen", String(localized: "Screen Sharing"),
         String(localized: "Let your agent see your screen."), "screen")
    ]
    nonisolated static let ids: Set<String> = Set(catalog.map { $0.0 })

    nonisolated struct Item: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let purpose: String
        let state: String
        let detail: String
        let action: String?
        fileprivate let previous: PluginInfo?
        fileprivate let target: String?
        fileprivate var prepared: PluginAction?
        fileprivate var scopedClient: ObjectIdentifier?
        fileprivate var scopedProfile: String?
        var summary = ""
        var installedVersion: String? { previous?.version }
        var releaseVersion: String? { target }
    }

    private nonisolated struct Failure: LocalizedError {
        let message: String
        init(_ text: String) { message = text }
        nonisolated var errorDescription: String? { message }
    }

    private func rpc(_ action: PluginAction) async throws -> JSONValue {
        try Task.checkCancellation()
        guard !client.isShutDown, !profile.isEmpty else { throw Failure("请重新连接并选择智能体。") }
        do {
            return try await client.call("plugins.manage", action.params(profile: profile), timeout: action.timeout)
        } catch let error as RPCError where error.code == -32601 || error.code == 4000 {
            throw Failure("网关不支持这项插件管理操作，请在服务器上检查 Hermes 版本和管理权限。")
        }
    }

    private func inventory() async throws -> [PluginInfo] {
        guard !profile.isEmpty, !client.isShutDown else { throw Failure("请重新连接并选择智能体。") }
        let value: JSONValue
        do {
            value = try await client.call("plugins.manage", ["action": "list", "profile": .string(profile)], timeout: .seconds(30))
        } catch let error as RPCError where error.code == -32601 || error.code == 4000 {
            throw Failure("网关不支持插件管理，请检查 Hermes 版本和当前档案的管理权限。")
        }
        guard let rows = value["plugins"]?.array else { throw Failure("网关未返回插件列表，请检查权限和连接。") }
        let parsed = rows.compactMap(PluginInfo.read)
        guard parsed.count == rows.count else { throw Failure("插件清单不完整，请检查网关版本。") }
        return parsed
    }

    // Each directory releases independently. A change to the shared Git HEAD alone
    // must never light up all four update buttons.
    private nonisolated static func release(_ id: String) async -> String? {
        guard ids.contains(id),
              let url = URL(string: "https://raw.githubusercontent.com/yyyyymmmmm/hermes-plugins/main/InkBot/\(id)/plugin.yaml"),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 256_000 else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        func field(_ name: String) -> String? {
            lines.first { $0.hasPrefix(name + ":") }?.dropFirst(name.count + 1)
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t"))
        }
        guard field("name") == id else { return nil }
        return field("version")
    }

    /// Pre-InkBot plugin names that must not run beside their `inkbot-*` replacement (same rule as the main
    /// chain, which only ever talks to `inkbot-*` routes): an enabled one blocks deployment until disabled.
    nonisolated static let retiredNames: [String: [String]] = [
        "inkbot-bridge": ["hermes-hq-push", "dispatch-push"],
        "inkbot-browser": ["hermes-hq-browser", "dispatch-browser"],
        "inkbot-proactive": ["hermes-hq-proactive"],
        "inkbot-screen": ["hermes-hq-screen", "dispatch-screen"],
    ]

    private func conflict(_ id: String, _ list: [PluginInfo]) -> String? {
        guard Self.ids.contains(id) else { return "未知插件" }
        if list.filter({ $0.name == id }).count > 1 { return "检测到同名插件，请先在网关核对安装来源。" }
        if let old = list.first(where: { $0.enabled && (Self.retiredNames[id] ?? []).contains($0.name) }) {
            return "请先备份并停用旧插件 \(old.name)，避免重复注册。"
        }
        return nil
    }

    /// The 0.1.0 reset: a higher version from a retired line (0.9.x, 3.x, a beta) is not "newer" than the
    /// 0.1.0 release — it must be redeployed onto the new line. A higher 0.1.x is genuinely newer.
    nonisolated static func isRetiredLine(installed: String, target: String) -> Bool {
        guard let comparison = AddOnChanges.compareVersions(installed, target), comparison > 0 else { return false }
        func line(_ version: String) -> [Int] {
            version.split(separator: "-").first.map { $0.split(separator: ".").prefix(2).compactMap { Int($0) } } ?? []
        }
        return line(installed) != line(target)
    }

    func check() async throws -> [Item] {
        let list = try await inventory()
        let installed = Self.ids.intersection(list.map(\.name))
        let versions = await withTaskGroup(of: (String, String?).self, returning: [String: String].self) { group in
            for id in installed {
                group.addTask { (id, await Self.release(id)) }
            }
            var result = [String: String]()
            for await (id, version) in group { result[id] = version }
            return result
        }
        var items = [Item]()
        for (id, title, purpose, _) in Self.catalog {
            try Task.checkCancellation()
            let plugin = list.first { $0.name == id }
            func row(_ state: String, _ detail: String, _ action: String? = nil) -> Item {
                Item(id: id, title: title, purpose: purpose, state: state, detail: detail, action: action,
                     previous: plugin, target: versions[id])
            }
            if let message = conflict(id, list) {
                items.append(row("blocked", message))
                continue
            }
            guard let plugin else {
                items.append(row("missing", "", "安装并启用"))
                continue
            }
            let version = plugin.version
            var note = "\(version) · "
            if let target = versions[id], let comparison = AddOnChanges.compareVersions(version, target) {
                if comparison < 0 {
                    items.append(row("update", "\(version) → \(target) · 使用网关记录的来源更新", "更新"))
                    continue
                }
                if Self.isRetiredLine(installed: version, target: target) {
                    items.append(row("update", "\(version) 是旧版本线 · 请部署 \(target)", "更新"))
                    continue
                }
                if comparison > 0 { note += "本地版本较新 · " }
            } else {
                note += "未能核对发布版本 · "
            }
            guard plugin.enabled else {
                items.append(row("disabled", note + "尚未启用", plugin.key == nil ? nil : "启用"))
                continue
            }
            do {
                let result = try await verify(id, version)
                items.append(row(result.0, note + result.1))
            } catch {
                try Task.checkCancellation()
                items.append(row("restart", note + "已启用，服务未验证。请检查权限或重启网关和面板后重新检查。"))
            }
        }
        return items
    }

    private func verify(_ id: String, _ version: String) async throws -> (String, String) {
        let endpoint = ["inkbot-bridge", "inkbot-proactive"].contains(id) ? "status" : "health"
        let value = try await PagesREST.json(client, "GET", "/api/plugins/\(id)/\(endpoint)",
            query: [URLQueryItem(name: "profile", value: profile)], timeout: 8)
        guard value["ok"]?.bool != false,
              id == "inkbot-browser" ? value["ok"]?.bool == true : value["plugin"]?.string == id
        else { throw Failure("服务响应无效") }
        if id == "inkbot-browser" || id == "inkbot-screen" {
            guard value["installed"]?.bool == true else { return ("blocked", "服务组件不完整，请检查服务器环境。") }
        }
        if id == "inkbot-screen" {
            guard value["ok"]?.bool == true else { throw Failure("服务响应无效") }
            if value["blocker"]?.string != nil || value["enabled"]?.bool != true {
                return ("blocked", "插件已响应，需在 Mac 检查助手、共享开关和授权。")
            }
            return ("current", "屏幕服务已响应，连接时仍需验证权限")
        }
        let key = id == "inkbot-bridge" ? "pluginVersion" : "version"
        guard !version.isEmpty, value[key]?.string == version else { return ("restart", "运行版本未匹配，请重启网关与面板后复查。") }
        if id == "inkbot-proactive", value["enabled"]?.bool != true {
            return ("current", "插件服务已验证，主动提醒未开启")
        }
        return ("current", "插件服务已验证")
    }

    private func revalidate(_ item: Item) async throws {
        guard Self.ids.contains(item.id), item.action != nil else { throw Failure("当前插件无可执行的操作。") }
        let list = try await inventory()
        if let message = conflict(item.id, list) { throw Failure(message) }
        let found = list.first { $0.name == item.id }
        guard found?.version == item.previous?.version, found?.enabled == item.previous?.enabled,
              found?.key == item.previous?.key, found?.source == item.previous?.source
        else { throw Failure("插件状态已变化，请重新检查。") }
    }

    func prepare(_ item: Item) async throws -> Item {
        try await revalidate(item)
        var copy = item
        copy.scopedClient = ObjectIdentifier(client)
        copy.scopedProfile = profile
        copy.summary = "\(profile) · \(item.title)\n\(item.detail)"
        switch item.state {
        case "missing":
            let source = Self.source(item.id)
            let raw = try await rpc(.inspect(identifier: source))
            let inspection = PluginResult.read(raw)
            try requireOK(inspection)
            guard let sha = inspection.sha, sha.count == 40, sha.allSatisfy(\.isHexDigit),
                  raw["agent"]?.bool == true, raw["agent_name"]?.string == item.id else { throw Failure("无法核实插件标识或 Git 提交，请检查网关版本和来源。") }
            copy.summary += "\n\(source)\n提交 \(sha)\n将在服务器安装并启用，插件会在目标档案中运行。"
            let extra = (inspection.capabilities?.summaryLines() ?? []) + inspection.warnings
            for line in extra { copy.summary += "\n" + PageStates.scrubbed(line) }
            copy.prepared = .install(identifier: source, force: false, enable: true, ref: nil,
                                     inspectedSha: sha, capabilityConsent: inspection.capabilityConsent)
        case "disabled":
            guard let key = item.previous?.key else { throw Failure("无法确认插件标识。") }
            copy.summary += "\n将在服务器运行该插件代码，可能需要重启。"
            copy.prepared = .toggle(key: key, enable: true)
        case "update":
            guard let target = item.target, await Self.release(item.id) == target else { throw Failure("发布版本已变化或无法连接，请重新检查。") }
            copy.summary += "\n请先备份并确认网关保存的安装来源可信。手动复制的插件可能需要手动更新。"
            copy.prepared = .update(name: item.id, accept: false)
        default: throw Failure("请重新检查插件。")
        }
        return copy
    }

    private func requireOK(_ result: PluginResult) throws {
        if result.consentRequired { throw Failure("需要额外权限，请在网关核对并授权。") }
        if result.scanBlocked { throw Failure("网关安全检查未通过，请在服务器查看扫描详情。") }
        guard result.ok else { throw Failure(PageStates.scrubbed(result.error ?? "网关未确认操作，请检查管理权限。")) }
    }

    private func requestReview(_ item: Item, _ action: PluginAction, report: String) throws -> Never {
        guard case let .install(identifier, false, true, nil, inspectedSha, consent) = action,
              let sha = inspectedSha, sha.count == 40, sha.allSatisfy(\.isHexDigit),
              item.state == "missing", item.previous == nil, identifier == Self.source(item.id),
              !report.isEmpty else { throw Failure("网关未批准本次安装，请检查扫描报告。") }
        var reviewed = item
        reviewed.prepared = .install(identifier: identifier, force: true, enable: true, ref: nil,
                                     inspectedSha: sha, capabilityConsent: consent)
        reviewed.summary += "\n确认后将使用 Hermes 的风险确认选项。该选项也允许替换同名插件，请勿同时从其他设备安装。"
        throw Review(item: reviewed, report: PageStates.scrubbed(report))
    }

    func perform(_ item: Item, progress: @MainActor (String) -> Void = { _ in }) async throws -> String {
        guard let action = item.prepared, item.scopedClient == ObjectIdentifier(client), item.scopedProfile == profile
        else { throw Failure("连接或档案已变化，请重新确认。") }
        progress("核对目标档案和安装状态")
        try await revalidate(item)
        guard !client.isShutDown, let store, store.client === client, !store.readOnlyGateway else {
            throw Failure("连接或权限已变化，请重新检查。")
        }
        try Task.checkCancellation()
        progress(item.state == "missing" ? "Hermes 正在下载、扫描并安装" : "正在提交插件变更")
        let result: PluginResult
        do {
            result = try await store.plugin(action, profile: profile)
        } catch let error as RPCError {
            if error.code == 5026, Self.caution(error.message, id: item.id) {
                try requestReview(item, action, report: error.message)
            }
            if error.data?["reason"]?.string == "source_moved" { throw Failure("发布版本已变化，请重新核对来源。") }
            if error.data?["reason"]?.string == "exists" { throw Failure("同名插件已存在，请刷新后管理。") }
            throw Failure(String(PageStates.scrubbed(error.message).prefix(800)))
        }
        if !result.ok, result.scanBlocked, result.scanVerdict?.lowercased() == "caution",
           !result.consentRequired, !result.scanFindings.isEmpty {
            try requestReview(item, action, report: result.scanFindings.joined(separator: "\n"))
        }
        try requireOK(result)
        progress("核对已安装版本和启用状态")
        guard let actual = try await inventory().first(where: { $0.name == item.id }) else {
            throw Failure("网关未列出该插件，请重新检查安装状态。")
        }
        if item.state == "disabled", !actual.enabled { throw Failure("插件仍未启用，请在网关检查权限。") }
        if item.state == "update", let target = item.target,
           (AddOnChanges.compareVersions(actual.version, target) ?? -1) < 0
            || Self.isRetiredLine(installed: actual.version, target: target) {
            throw Failure("未检测到目标版本，请检查安装来源和网关更新权限。")
        }
        if !actual.enabled { return "已安装 \(actual.version)，请按需启用。" }
        if result.needsRestart { return "需要重启网关与面板，再检查运行版本。" }
        return "网关已登记变更，请以复查后的服务状态为准。"
    }
}
