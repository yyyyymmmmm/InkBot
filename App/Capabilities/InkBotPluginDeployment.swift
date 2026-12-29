import Foundation

/// Read from the active profile on every check. A successful mutation acknowledges the
/// registry only. The next check independently tests the dashboard service.
@MainActor
struct InkBotPluginDeployment {
    let client: any GatewayClient
    let profile: String
    var store: CapabilitiesStore? = nil
    var releaseFeed: @Sendable (Bool) async -> InkBotReleaseFeed.Snapshot? = { force in
        await InkBotReleaseFeed.current(force: force)
    }

    nonisolated struct Review: Error, Identifiable, Sendable {
        let item: Item
        let report: String
        var id: String { item.id }
    }

    // The RPC transport on Hermes 1.0.4 returns only the scanner's formatted
    // refusal. Require its complete header, exact source, and explicit verdict.
    nonisolated static func caution(_ message: String, id: String) -> Bool {
        guard ids.contains(id) else { return false }
        return scanRequiresConfirmation(message, id: id)
    }

    private nonisolated static func scanRequiresConfirmation(_ message: String, id: String) -> Bool {
        let lines = message.components(separatedBy: "\n")
        guard lines.count >= 3, lines[1].isEmpty,
              lines[0].range(of: #"^Security scan blocked plugin install: Requires confirmation \(caution verdict, [0-9]+ findings?\)$"#, options: .regularExpression) != nil,
              lines[2] == "Scan: " + id + " (" + source(id) + "/community)  Verdict: CAUTION",
              !message.uppercased().contains("VERDICT: DANGEROUS") else { return false }
        return true
    }

    nonisolated static func source(_ id: String) -> String {
        "https://github.com/" + InkBotReleaseFeed.repository + ".git#InkBot/" + id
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
        fileprivate let releaseCommit: String?
        let releaseTag: String?
        var changeVersion: String? = nil
        var service: InkBotServiceState = .unknown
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
            if state == "update" || state == "missing" {
                guard let target else { return false }
                return AddOnChanges.compareVersions(version, target) == 0
            }
            return version == previous?.version
        }
        var installedVersion: String? { previous?.version }
        var releaseVersion: String? { target }
        var releaseKnown: Bool {
            guard target != nil else { return false }
            return previous.map { InkBotPluginDeployment.validVersion($0.version) } ?? true
        }
        var requiresManualUpdate: Bool { state == "update" && action == nil }
        var hasReleaseChange: Bool {
            if state == "update" { return true }
            guard state == "disabled", let installedVersion, let releaseVersion else { return false }
            return InkBotPluginDeployment.shouldUpdate(id: id, from: installedVersion, to: changeVersion ?? releaseVersion)
        }
    }

    private nonisolated struct Failure: LocalizedError {
        let message: String
        init(_ text: String) { message = text }
        nonisolated var errorDescription: String? { message }
    }

    /// No response (timeout, cancellation, loss of connection) is not an explicit refusal.
    /// An acknowledgement always takes precedence over a later failed service probe.
    nonisolated static func isDefiniteFailure(_ error: Error) -> Bool {
        if error is Failure { return true }
        if let rpc = error as? RPCError { return [-32601, -32602, 4000, 4017, 4019, 4021, 5026].contains(rpc.code) }
        if let http = error as? HTTPError { return [400, 401, 403, 404, 409, 422].contains(http.status) }
        return false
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
        let parsed = rows.compactMap { row -> PluginInfo? in
            guard var info = PluginInfo.read(row) else { return nil }
            // Pinned installs cannot be moved by plugins.manage update, even when a
            // stale daily-check result still reports update_available.
            if RosterText.trimmed(row["pinned_sha"]) != nil { info.updateAvailable = false }
            return info
        }
        guard parsed.count == rows.count else { throw Failure(String(localized: "The plugin list is incomplete; check the gateway version.")) }
        return parsed
    }

    /// Compare component versions only. Neither the bundle tag, Git SHA nor an
    /// earlier naming scheme can justify offering a downgrade to a newer install.
    nonisolated static func validVersion(_ value: String) -> Bool {
        value.utf8.count <= 96 && value.range(
            of: #"^[vV]?[0-9]+(?:\.[0-9]+){1,3}(?:-[0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*)?(?:\+[0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*)?\z"#,
            options: .regularExpression
        ) != nil && AddOnChanges.isValidVersion(value)
    }

    nonisolated static func shouldUpdate(id: String, from: String, to: String) -> Bool {
        ids.contains(id) && validVersion(from) && validVersion(to)
            && (AddOnChanges.compareVersions(from, to) ?? 0) < 0
    }

    /// A copied directory has no trusted upstream. An unpinned Git or catalog
    /// installation is eligible only if Hermes reports this exact release.
    nonisolated static func canUpdate(_ plugin: PluginInfo, target: String, commit: String) -> Bool {
        guard plugin.updateAvailable, commit.count == 40, commit.allSatisfy(\.isHexDigit),
              shouldUpdate(id: plugin.name, from: plugin.version, to: target) else { return false }
        if let name = plugin.catalogName {
            return ["catalog", "user", "git"].contains(plugin.source) && name == plugin.name && plugin.catalogSha?.lowercased() == commit.lowercased()
                && plugin.catalogVersion == target
        }
        return plugin.source == "git" && plugin.updateTarget?.lowercased() == commit.lowercased()
    }

    private func confirmRelease(_ item: Item) async throws -> String {
        guard let target = item.releaseVersion, let commit = item.releaseCommit,
              let fresh = await releaseFeed(true), fresh.versions[item.id] == target,
              fresh.commit == commit, fresh.tag == item.releaseTag else {
            throw Failure(String(localized: "The release version changed or could not be reached; please check again."))
        }
        return commit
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

    func check(force: Bool = false) async throws -> [Item] {
        let list = try await inventory()
        let release = await releaseFeed(force)
        try Task.checkCancellation()
        // Four independent service reads. A timeout on one must not add four
        // sequential network deadlines or change the state of the other three.
        let items = await withChildTasks(of: Item.self) { group in
            for id in InkBotPluginNames.ids {
                group.addTask { await self.checkedItem(id, list: list, release: release) }
            }
            var results = [String: Item]()
            while let item = await group.next() { results[item.id] = item }
            return InkBotPluginNames.ids.compactMap { results[$0] }
        }
        try Task.checkCancellation()
        return items
    }

    private func checkedItem(_ id: String, list: [PluginInfo], release: InkBotReleaseFeed.Snapshot?) async -> Item {
        let title = InkBotPluginNames.title(id) ?? id
        let purpose = InkBotPluginNames.purpose(id) ?? ""
        let plugin = list.first { $0.name == id }
        let target = release.flatMap { feed -> String? in
            guard feed.commit.count == 40, feed.commit.allSatisfy(\.isHexDigit),
                  let version = feed.versions[id], Self.validVersion(version) else { return nil }
            return version
        }
        func row(_ state: String, _ detail: String, _ action: String? = nil, service: InkBotServiceState = .unknown) -> Item {
            Item(id: id, title: title, purpose: purpose, state: state, detail: detail, action: action,
                 previous: plugin, target: target, releaseCommit: release?.commit, releaseTag: release?.tag, changeVersion: release?.changedIn[id], service: service)
        }
        if let message = conflict(id, list) {
            return row("blocked", message)
        }
        guard let plugin else {
            return row("missing", purpose, target == nil ? nil : String(localized: "Install & enable"))
        }
        let version = plugin.version
        // Enabling a plugin is distinct from turning on a feature inside it.
        guard plugin.enabled else {
            return row("disabled", String(localized: "Not enabled"), plugin.key == nil ? nil : String(localized: "Enable"), service: .off)
        }
        let service: InkBotServiceState
        do { service = try await verify(id, version) }
        catch { service = .unavailable }

        // Keep service readiness visible during a release outage, and keep the reason a
        // feature is unavailable even when a newer release can also be offered.
        if let target, let release, Self.shouldUpdate(id: id, from: version, to: release.changedIn[id] ?? target) {
            let managed = Self.canUpdate(plugin, target: target, commit: release.commit)
            return row("update", service.detail, managed ? String(localized: "Update") : nil, service: service)
        }
        return row(service.deploymentState, service.detail, service: service)
    }

    private func verify(_ id: String, _ version: String) async throws -> InkBotServiceState {
        let endpoint = ["inkbot-bridge", "inkbot-proactive"].contains(id) ? "status" : "health"
        var query = [URLQueryItem(name: "profile", value: profile)]
        if id == "inkbot-proactive" { query.append(URLQueryItem(name: "health", value: "true")) }
        let value = try await PagesREST.json(client, "GET", AppPagesPath.pluginEndpoint(id, endpoint),
                                             query: query, timeout: 8)
        if id == "inkbot-proactive", let actual = value["profile"], actual.string != profile { return .unavailable }
        return InkBotServiceState.read(id: id, installed: version, response: value)
    }

    /// The legacy per-plugin RPC has no deferred activation contract. Check immediately
    /// before writing, including other profiles. A connected but idle chat is harmless.
    /// Managed suite installs perform their own authoritative check on the host.
    nonisolated static func safeToChange(_ snapshot: JSONValue) -> Bool {
        guard let rows = snapshot["sessions"]?.array, snapshot["busy"]?.bool != true,
              snapshot["running"]?.bool != true else { return false }
        return rows.allSatisfy { row in
            row["status"]?.string == "idle" && row["running"]?.bool != true && row["busy"]?.bool != true
        }
    }

    private func requireIdle() async throws {
        let snapshot: JSONValue
        do { snapshot = try await client.chatActiveSessions(.object([:]), timeout: .seconds(8)) }
        catch is CancellationError { throw CancellationError() }
        catch { throw Failure(String(localized: "Couldn’t check for running tasks. Try again later.")) }
        guard Self.safeToChange(snapshot) else {
            throw Failure(String(localized: "Wait for current tasks to finish."))
        }
    }

    private func revalidate(_ item: Item) async throws {
        guard Self.ids.contains(item.id), item.action != nil else { throw Failure(String(localized: "This plugin has no action to run.")) }
        let list = try await inventory()
        if let message = conflict(item.id, list) { throw Failure(message) }
        let found = list.first { $0.name == item.id }
        guard found?.version == item.previous?.version, found?.enabled == item.previous?.enabled,
              found?.key == item.previous?.key, found?.source == item.previous?.source
        else { throw Failure(String(localized: "The plugin state changed; please check again.")) }
        if item.state == "update" {
            guard let found, let target = item.releaseVersion, let commit = item.releaseCommit,
                  Self.canUpdate(found, target: target, commit: commit)
            else { throw Failure(String(localized: "Update this plugin on the host.")) }
        }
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
            let commit = try await confirmRelease(item)
            let raw = try await rpc(.inspect(identifier: source, ref: commit))
            let inspection = PluginResult.read(raw)
            try requireOK(inspection)
            guard let sha = inspection.sha, sha.lowercased() == commit.lowercased(),
                  Self.inspectedIdentity(raw) == item.id else { throw Failure(String(localized: "Could not verify the plugin identity or Git commit; check the gateway version and source.")) }
            copy.summary += String(localized: "\n\(source)\nCommit \(sha)\nIt will be installed and enabled on the server and run in the target profile.")
            let extra = (inspection.capabilities?.summaryLines() ?? []) + inspection.warnings
            for line in extra { copy.summary += "\n" + PageStates.scrubbed(line) }
            copy.prepared = .install(identifier: source, force: false, enable: true, ref: commit,
                                     inspectedSha: sha, capabilityConsent: inspection.capabilityConsent)
        case "disabled":
            guard let key = item.previous?.key else { throw Failure(String(localized: "Could not confirm the plugin identity.")) }
            copy.summary += String(localized: "\nThis plugin's code will run on the server; a restart may be needed.")
            copy.prepared = .toggle(key: key, enable: true)
        case "update":
            _ = try await confirmRelease(item)
            copy.summary += String(localized: "\nConfirm the gateway's recorded source before updating.")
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
        guard case let .install(identifier, false, true, ref, inspectedSha, consent) = action,
              let ref, ref == item.releaseCommit, ref.lowercased() == inspectedSha?.lowercased(),
              let sha = inspectedSha, sha.count == 40, sha.allSatisfy(\.isHexDigit),
              item.state == "missing", item.previous == nil, identifier == Self.source(item.id),
              !report.isEmpty else { throw Failure(String(localized: "The gateway did not approve this install; check the scan report.")) }
        var reviewed = item
        reviewed.prepared = .install(identifier: identifier, force: true, enable: true, ref: ref,
                                     inspectedSha: sha, capabilityConsent: consent)
        reviewed.summary += String(localized: "\nConfirming uses Hermes's risk-confirmation option. It also allows replacing a same-name plugin; do not install from another device at the same time.")
        throw Review(item: reviewed, report: PageStates.scrubbed(report))
    }

    func perform(_ item: Item, wrote: @MainActor () -> Void = {}, progress: @MainActor (String) -> Void = { _ in }) async throws -> String {
        guard let action = item.prepared, item.scopedClient == ObjectIdentifier(client), item.scopedProfile == profile
        else { throw Failure(String(localized: "The connection or profile changed; please confirm again.")) }
        progress(String(localized: "Checking the target profile and install state"))
        if item.state == "update" || item.state == "missing" {
            _ = try await confirmRelease(item)
        }
        try await revalidate(item)
        try await requireIdle()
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
            if error.code == 4021, item.state == "update" {
                throw Failure(String(localized: "Update this plugin on the host."))
            }
            guard Self.isDefiniteFailure(error) else { throw error }
            throw Failure(String(PageStates.scrubbed(error.message).prefix(800)))
        }
        if !result.ok, result.scanBlocked, result.scanVerdict?.lowercased() == "caution",
           !result.consentRequired, !result.scanFindings.isEmpty {
            try requestReview(item, action, report: result.scanFindings.joined(separator: "\n"))
        }
        // An empty or malformed reply is not an explicit gateway refusal.
        if !result.ok, result.error == nil, !result.consentRequired, !result.scanBlocked {
            throw URLError(.cannotParseResponse)
        }
        try requireOK(result)
        wrote()
        progress(String(localized: "Checking the installed version and enabled state"))
        guard let actual = try await inventory().first(where: { $0.name == item.id }) else {
            throw Failure(String(localized: "The gateway did not list this plugin; check the install state again."))
        }
        if item.state == "disabled", !actual.enabled { throw Failure(String(localized: "The plugin is still not enabled; check permissions on the gateway.")) }
        if item.state == "update" || item.state == "missing", let target = item.target,
           AddOnChanges.compareVersions(actual.version, target) != 0 {
            throw Failure(String(localized: "The target version was not detected; check the install source and gateway update permissions."))
        }
        if !actual.enabled { return String(localized: "Installed \(actual.version); enable it as needed.") }
        if result.needsRestart { return InkBotServiceState.pendingActivation.detail }
        return String(localized: "The gateway recorded the change; trust the service state after re-checking.")
    }
}

// This optional plugin has its own version, provenance and consent. It is
// deliberately outside `ids`, suite operations and recommended deployments.
extension InkBotPluginDeployment {
    nonisolated static let routesID = "inkbot-routes"

    nonisolated struct RoutesInstall: Equatable {
        let plugin: PluginInfo
        let source, revision, pinned: String?

        var managed: Bool {
            ["git", "user"].contains(plugin.source) && plugin.catalogName == nil &&
                source == InkBotPluginDeployment.source(InkBotPluginDeployment.routesID) &&
                revision?.utf8.count == 40 && revision?.allSatisfy(\.isHexDigit) == true && pinned == revision
        }

        var lanTLS: Bool? {
            let fields = plugin.schema.filter { $0.key == "lan_tls" }
            guard fields.count == 1, let field = fields.first, field.type == "boolean", field.env == nil else { return nil }
            return field.value?.bool
        }

        func older(than release: InkBotReleaseFeed.RoutesRelease) -> Bool {
            InkBotPluginDeployment.validVersion(plugin.version) &&
                (AddOnChanges.compareVersions(plugin.version, release.version) ?? 0) < 0
        }
    }

    func routesInstall() async throws -> RoutesInstall? {
        try Task.checkCancellation()
        guard !client.isShutDown, !profile.isEmpty else { throw Failure(String(localized: "Reconnect and choose an agent.")) }
        let list = try await client.managePlugins(["action": "list", "profile": .string(profile)], timeout: .seconds(30))
        guard let rows = list["plugins"]?.array, rows.allSatisfy({ RosterText.trimmed($0["name"]) != nil }) else {
            throw Failure(String(localized: "The gateway did not return a plugin list; check permissions and the connection."))
        }
        let matches = rows.filter { RosterText.trimmed($0["name"]) == Self.routesID || RosterText.trimmed($0["key"]) == Self.routesID }
        guard let row = matches.first else { return nil }
        guard matches.count == 1, let plugin = PluginInfo.read(row), plugin.name == Self.routesID,
              plugin.key == Self.routesID, ["enabled", "disabled", "not enabled"].contains(row["status"]?.string ?? "") else {
            throw Failure(String(localized: "Could not confirm the plugin identity."))
        }
        return RoutesInstall(plugin: plugin, source: row["installed_source"]?.string,
                             revision: row["installed_sha"]?.string, pinned: row["pinned_sha"]?.string)
    }

    enum RoutesChange {
        case install(InkBotReleaseFeed.RoutesRelease), enable, allowLAN
    }

    struct RoutesReview: Identifiable {
        let id = UUID()
        let change: RoutesChange
        let previous: RoutesInstall?
        let action: PluginAction
        let clientID: ObjectIdentifier
        let profile: String
        let summary: String

        var replacesFiles: Bool {
            if case .install(_, true, _, _, _, _) = action { return true }
            return false
        }
    }

    func reviewRoutes(_ change: RoutesChange, previous: RoutesInstall?) async throws -> RoutesReview {
        let id = Self.routesID
        let action: PluginAction
        var summary = client.account.label + " · " + profile + "\n" + id + "\n"
        let changed = Failure(String(localized: "The plugin state changed; please check again."))
        switch change {
        case .install(let release):
            if let previous {
                guard previous.managed, previous.older(than: release), previous.revision != release.commit else { throw changed }
            }
            guard await releaseFeed(true)?.routesRelease == release else {
                throw Failure(String(localized: "The release version changed or could not be reached; please check again."))
            }
            let source = Self.source(id)
            let raw = try await rpc(.inspect(identifier: source, ref: release.commit))
            let result = PluginResult.read(raw)
            try requireOK(result)
            let identities = ["agent_name", "name", "plugin_name"].compactMap { RosterText.trimmed(raw[$0]) }
            guard result.sha?.lowercased() == release.commit, Set(identities) == [id],
                  raw["insecure"]?.bool != true, raw["desktop"]?.bool != true else {
                throw Failure(String(localized: "Could not verify the plugin identity or Git commit; check the gateway version and source."))
            }
            summary += "\(release.version) · \(release.tag)\n\(source)\n\(release.commit)\n"
            if previous != nil {
                // Hermes update cannot move a --ref pin. Force also accepts CAUTION;
                // disclose this before consent and never replace untracked installs.
                summary += String(localized: "Replace the pinned plugin? This overwrites code edits and accepts Hermes caution warnings. Dangerous scans still block installation. Back up local edits first.") + "\n"
            }
            for line in (result.capabilities?.summaryLines() ?? []) + result.warnings { summary += PageStates.scrubbed(line) + "\n" }
            action = .install(identifier: source, force: previous != nil, enable: previous?.plugin.enabled ?? true,
                              ref: release.commit, inspectedSha: release.commit, capabilityConsent: result.capabilityConsent)
        case .enable:
            guard let previous, previous.managed, !previous.plugin.enabled else { throw changed }
            action = .toggle(key: id, enable: true)
        case .allowLAN:
            guard let previous, previous.managed, previous.plugin.enabled, previous.lanTLS == false else { throw changed }
            summary += String(localized: "Allow authorized clients to open a private HTTPS port on this gateway? After verifying the gateway, InkBot can use your sign-in over the LAN. Keep the port off the public internet.")
            action = .settings(key: id, values: ["lan_tls": .bool(true)])
        }
        switch change {
        case .allowLAN: break
        case .install, .enable:
            summary += String(localized: "When enabled, this plugin shares gateway addresses with authorized clients. Existing LAN permissions still apply.")
        }
        return RoutesReview(change: change, previous: previous, action: action, clientID: ObjectIdentifier(client), profile: profile, summary: summary)
    }

    func applyRoutes(_ review: RoutesReview, stillCurrent: () -> Bool) async throws -> RoutesReview? {
        guard review.clientID == ObjectIdentifier(client), review.profile == profile, stillCurrent() else {
            throw Failure(String(localized: "The connection or profile changed; please confirm again."))
        }
        if case .install(let release) = review.change, await releaseFeed(true)?.routesRelease != release {
            throw Failure(String(localized: "The release version changed or could not be reached; please check again."))
        }
        guard try await routesInstall() == review.previous else { throw Failure(String(localized: "The plugin state changed; please check again.")) }
        try await requireIdle()
        try Task.checkCancellation()
        guard review.clientID == ObjectIdentifier(client), review.profile == profile, let store, store.client === client,
              !store.readOnlyGateway, !client.isShutDown, stillCurrent() else {
            throw Failure(String(localized: "The connection or profile changed; please confirm again."))
        }
        let result: PluginResult
        do { result = try await store.plugin(review.action, profile: profile) }
        catch let error as RPCError {
            guard error.code == 5026, review.previous == nil, case .install(let release) = review.change,
                  case let .install(source, false, true, ref, sha, consent) = review.action,
                  source == Self.source(Self.routesID), ref == release.commit, sha == ref,
                  Self.scanRequiresConfirmation(error.message, id: Self.routesID) else { throw error }
            let retry = PluginAction.install(identifier: source, force: true, enable: true, ref: ref, inspectedSha: sha, capabilityConsent: consent)
            return RoutesReview(change: review.change, previous: nil, action: retry, clientID: review.clientID, profile: profile,
                                summary: review.summary + "\n" + PageStates.scrubbed(error.message) + String(localized: "\nConfirming uses Hermes's risk-confirmation option. It also allows replacing a same-name plugin; do not install from another device at the same time."))
        }
        try requireOK(result)
        guard result.name == Self.routesID, let actual = try await routesInstall() else {
            throw Failure(String(localized: "The gateway did not list this plugin; check the install state again."))
        }
        let verified: Bool
        switch review.change {
        case .install(let release):
            verified = actual.managed && actual.revision == release.commit && actual.plugin.version == release.version &&
                actual.plugin.enabled == (review.previous?.plugin.enabled ?? true)
        case .enable: verified = actual.managed && actual.revision == review.previous?.revision && actual.plugin.enabled
        case .allowLAN: verified = actual.managed && actual.revision == review.previous?.revision && actual.plugin.enabled && actual.lanTLS == true
        }
        guard verified else { throw Failure(String(localized: "The plugin state changed; please check again.")) }
        return nil
    }
}
