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

    // Names and purposes follow the locale (InkBotPluginNames): 手机互联 / 浏览器 / 主动提醒 / 屏幕共享.
    nonisolated static let ids: Set<String> = Set(InkBotPluginNames.ids)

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

        /// A fresh service check may now be current for a different release. Verify the
        /// version requested by this review, not just that some version responds.
        func verified(after next: Item?, catalogOK: Bool) -> Bool {
            guard let next, id == next.id, next.state == "current",
                  let version = next.installedVersion, !version.isEmpty,
                  id != "inkbot-bridge" || catalogOK else { return false }
            if state == "update" {
                guard let target, let order = AddOnChanges.compareVersions(version, target) else { return false }
                return order >= 0 && !InkBotPluginDeployment.isRetiredLine(installed: version, target: target)
            }
            return true
        }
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
        guard !client.isShutDown, !profile.isEmpty else { throw Failure(String(localized: "Reconnect and choose an agent.")) }
        do {
            return try await client.managePlugins(action.params(profile: profile), timeout: action.timeout)
        } catch let error as RPCError {
            if Self.isUnsupportedAction(error) {
                throw Failure(String(localized: "This version of Hermes doesn’t support pre-install checks. Update Hermes and try again."))
            }
            let reason = PageStates.scrubbed(error.plainReason)
            throw Failure(reason.isEmpty ? String(localized: "The gateway did not answer the plugin check. Try again.") : reason)
        }
    }

    /// Hermes Desktop treats 4017 (unknown `plugins.manage` action) and JSON-RPC -32601 (unknown method) as a
    /// gateway that predates the action. Both become one plain sentence instead of raw RPC wording.
    nonisolated static func isUnsupportedAction(_ error: RPCError) -> Bool {
        error.code == 4017 || error.code == -32601
    }

    /// A standalone gateway plugin's inspect answer names it `name` / `plugin_name`; only Hermes Desktop agent
    /// plugins carry `agent_name` (and `agent: true`). InkBot's four plugins are `kind: standalone`.
    nonisolated static func inspectedIdentity(_ raw: JSONValue) -> String? {
        RosterText.trimmed(raw["agent_name"]) ?? RosterText.trimmed(raw["plugin_name"]) ?? RosterText.trimmed(raw["name"])
    }

    private func inventory() async throws -> [PluginInfo] {
        guard !profile.isEmpty, !client.isShutDown else { throw Failure(String(localized: "Reconnect and choose an agent.")) }
        let value: JSONValue
        do {
            value = try await client.managePlugins(["action": "list", "profile": .string(profile)], timeout: .seconds(30))
        } catch let error as RPCError where error.code == -32601 || error.code == 4000 {
            throw Failure(String(localized: "The gateway does not support plugin management; check the Hermes version and this profile's admin permissions."))
        }
        guard let rows = value["plugins"]?.array else { throw Failure(String(localized: "The gateway did not return a plugin list; check permissions and the connection.")) }
        let parsed = rows.compactMap(PluginInfo.read)
        guard parsed.count == rows.count else { throw Failure(String(localized: "The plugin list is incomplete; check the gateway version.")) }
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
        guard Self.ids.contains(id) else { return String(localized: "Unknown plugin") }
        if list.filter({ $0.name == id }).count > 1 { return String(localized: "A plugin with the same name was detected; check its install source on the gateway first.") }
        if let old = list.first(where: { $0.enabled && (Self.retiredNames[id] ?? []).contains($0.name) }) {
            return String(localized: "Back up and disable the old plugin \(old.name) first to avoid duplicate registration.")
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
        // Not `withTaskGroup`: optimized builds abort when a child finishes into a destroyed group (ChildTasks.swift).
        let versions = await withChildTasks(of: (String, String?).self) { group in
            for id in installed {
                group.addTask { (id, await Self.release(id)) }
            }
            var result = [String: String]()
            while let (id, version) = await group.next() { result[id] = version }
            return result
        }
        var items = [Item]()
        for id in InkBotPluginNames.ids {
            let title = InkBotPluginNames.title(id) ?? id
            let purpose = InkBotPluginNames.purpose(id) ?? ""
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
                items.append(row("missing", purpose, String(localized: "Install & enable")))
                continue
            }
            let version = plugin.version
            var note = "\(version) · "
            if let target = versions[id], let comparison = AddOnChanges.compareVersions(version, target) {
                if comparison < 0 {
                    items.append(row("update", String(localized: "\(version) → \(target) · Update from the source the gateway recorded"), String(localized: "Update")))
                    continue
                }
                if Self.isRetiredLine(installed: version, target: target) {
                    items.append(row("update", String(localized: "\(version) is a retired version line · Deploy \(target)"), String(localized: "Update")))
                    continue
                }
                if comparison > 0 { note += String(localized: "Local version is newer · ") }
            } else {
                note += String(localized: "Could not verify the release version · ")
            }
            guard plugin.enabled else {
                items.append(row("disabled", note + String(localized: "Not enabled yet"), plugin.key == nil ? nil : String(localized: "Enable")))
                continue
            }
            do {
                let result = try await verify(id, version)
                items.append(row(result.0, note + result.1))
            } catch {
                try Task.checkCancellation()
                items.append(row("restart", note + String(localized: "Enabled, but the service was not verified. Check permissions or restart the gateway and dashboard, then check again.")))
            }
        }
        return items
    }

    private func verify(_ id: String, _ version: String) async throws -> (String, String) {
        let endpoint = ["inkbot-bridge", "inkbot-proactive"].contains(id) ? "status" : "health"
        let value = try await PagesREST.json(client, "GET", AppPagesPath.pluginEndpoint(id, endpoint),
            query: [URLQueryItem(name: "profile", value: profile)], timeout: 8)
        guard value["ok"]?.bool != false,
              id == "inkbot-browser" ? value["ok"]?.bool == true : value["plugin"]?.string == id
        else { throw Failure(String(localized: "Invalid service response")) }
        if id == "inkbot-browser" || id == "inkbot-screen" {
            guard value["installed"]?.bool == true else { return ("blocked", String(localized: "Service components are incomplete; check the server environment.")) }
        }
        if id == "inkbot-screen" {
            guard value["ok"]?.bool == true else { throw Failure(String(localized: "Invalid service response")) }
            if value["blocker"]?.string != nil || value["enabled"]?.bool != true {
                return ("blocked", String(localized: "The plugin responded; check the helper, sharing switch and authorization on the Mac."))
            }
            return ("current", String(localized: "The screen service responded; permissions are still verified when connecting"))
        }
        let key = id == "inkbot-bridge" ? "pluginVersion" : "version"
        guard !version.isEmpty, value[key]?.string == version else { return ("restart", String(localized: "The running version does not match; restart the gateway and dashboard, then re-check.")) }
        if id == "inkbot-proactive", value["enabled"]?.bool != true {
            return ("current", String(localized: "Plugin service verified; proactive reminders are off"))
        }
        return ("current", String(localized: "Plugin service verified"))
    }

    private func revalidate(_ item: Item) async throws {
        guard Self.ids.contains(item.id), item.action != nil else { throw Failure(String(localized: "This plugin has no action to run.")) }
        let list = try await inventory()
        if let message = conflict(item.id, list) { throw Failure(message) }
        let found = list.first { $0.name == item.id }
        guard found?.version == item.previous?.version, found?.enabled == item.previous?.enabled,
              found?.key == item.previous?.key, found?.source == item.previous?.source
        else { throw Failure(String(localized: "The plugin state changed; please check again.")) }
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
                  Self.inspectedIdentity(raw) == item.id else { throw Failure(String(localized: "Could not verify the plugin identity or Git commit; check the gateway version and source.")) }
            copy.summary += String(localized: "\n\(source)\nCommit \(sha)\nIt will be installed and enabled on the server and run in the target profile.")
            let extra = (inspection.capabilities?.summaryLines() ?? []) + inspection.warnings
            for line in extra { copy.summary += "\n" + PageStates.scrubbed(line) }
            copy.prepared = .install(identifier: source, force: false, enable: true, ref: nil,
                                     inspectedSha: sha, capabilityConsent: inspection.capabilityConsent)
        case "disabled":
            guard let key = item.previous?.key else { throw Failure(String(localized: "Could not confirm the plugin identity.")) }
            copy.summary += String(localized: "\nThis plugin's code will run on the server; a restart may be needed.")
            copy.prepared = .toggle(key: key, enable: true)
        case "update":
            guard let target = item.target, await Self.release(item.id) == target else { throw Failure(String(localized: "The release version changed or could not be reached; please check again.")) }
            copy.summary += String(localized: "\nBack up first and make sure the install source the gateway recorded is trusted. A manually copied plugin may need a manual update.")
            copy.prepared = .update(name: item.id, accept: false)
        default: throw Failure(String(localized: "Please check the plugin again."))
        }
        return copy
    }

    private func requireOK(_ result: PluginResult) throws {
        if result.consentRequired { throw Failure(String(localized: "Extra permission is needed; review and authorize it on the gateway.")) }
        if result.scanBlocked { throw Failure(String(localized: "The gateway security scan did not pass; see the scan details on the server.")) }
        guard result.ok else { throw Failure(PageStates.scrubbed(result.error ?? String(localized: "The gateway did not confirm the action; check admin permissions."))) }
    }

    private func requestReview(_ item: Item, _ action: PluginAction, report: String) throws -> Never {
        guard case let .install(identifier, false, true, nil, inspectedSha, consent) = action,
              let sha = inspectedSha, sha.count == 40, sha.allSatisfy(\.isHexDigit),
              item.state == "missing", item.previous == nil, identifier == Self.source(item.id),
              !report.isEmpty else { throw Failure(String(localized: "The gateway did not approve this install; check the scan report.")) }
        var reviewed = item
        reviewed.prepared = .install(identifier: identifier, force: true, enable: true, ref: nil,
                                     inspectedSha: sha, capabilityConsent: consent)
        reviewed.summary += String(localized: "\nConfirming uses Hermes's risk-confirmation option. It also allows replacing a same-name plugin; do not install from another device at the same time.")
        throw Review(item: reviewed, report: PageStates.scrubbed(report))
    }

    func perform(_ item: Item, wrote: @MainActor () -> Void = {}, progress: @MainActor (String) -> Void = { _ in }) async throws -> String {
        guard let action = item.prepared, item.scopedClient == ObjectIdentifier(client), item.scopedProfile == profile
        else { throw Failure(String(localized: "The connection or profile changed; please confirm again.")) }
        progress(String(localized: "Checking the target profile and install state"))
        try await revalidate(item)
        if item.state == "update" {
            guard let target = item.target, await Self.release(item.id) == target else {
                throw Failure(String(localized: "The release version changed or could not be reached; please check again."))
            }
        }
        guard !client.isShutDown, let store, store.client === client, !store.readOnlyGateway else {
            throw Failure(String(localized: "The connection or permissions changed; please check again."))
        }
        try Task.checkCancellation()
        progress(item.state == "missing" ? String(localized: "Hermes is downloading, scanning and installing") : String(localized: "Submitting the plugin change"))
        let result: PluginResult
        do {
            result = try await store.plugin(action, profile: profile)
        } catch let error as RPCError {
            if error.code == 5026, Self.caution(error.message, id: item.id) {
                try requestReview(item, action, report: error.message)
            }
            if error.data?["reason"]?.string == "source_moved" { throw Failure(String(localized: "The release version changed; check the source again.")) }
            if error.data?["reason"]?.string == "exists" { throw Failure(String(localized: "A plugin with the same name already exists; refresh, then manage it.")) }
            throw Failure(String(PageStates.scrubbed(error.message).prefix(800)))
        }
        if !result.ok, result.scanBlocked, result.scanVerdict?.lowercased() == "caution",
           !result.consentRequired, !result.scanFindings.isEmpty {
            try requestReview(item, action, report: result.scanFindings.joined(separator: "\n"))
        }
        try requireOK(result)
        wrote()
        progress(String(localized: "Checking the installed version and enabled state"))
        guard let actual = try await inventory().first(where: { $0.name == item.id }) else {
            throw Failure(String(localized: "The gateway did not list this plugin; check the install state again."))
        }
        if item.state == "disabled", !actual.enabled { throw Failure(String(localized: "The plugin is still not enabled; check permissions on the gateway.")) }
        if item.state == "update", let target = item.target,
           (AddOnChanges.compareVersions(actual.version, target) ?? -1) < 0
            || Self.isRetiredLine(installed: actual.version, target: target) {
            throw Failure(String(localized: "The target version was not detected; check the install source and gateway update permissions."))
        }
        if !actual.enabled { return String(localized: "Installed \(actual.version); enable it as needed.") }
        if result.needsRestart { return String(localized: "Restart the gateway and dashboard, then check the running version.") }
        return String(localized: "The gateway recorded the change; trust the service state after re-checking.")
    }
}
