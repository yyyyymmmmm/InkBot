// Skills and Connectors for one bot (spec 1x-settings §9): the gateway's REST routes and MCP RPCs, scoped with
// `?profile=<bot>` (the web shim's rule). Writes are one at a time per bot. No hosted connectors, no MCP config edits.

import Foundation

@MainActor final class CapabilitiesStore: CapabilitiesService {
    let client: any GatewayClient
    /// The read-only testing switch: every write here refuses.
    var readOnlyGateway = false
    /// Install/uninstall polling cadence (`POLL_MS`).
    var pollInterval: Duration = .milliseconds(1200)
    /// Toggles queued per bot (the gateway saves one disabled list per profile).
    private var tails: [String: Task<Void, Never>] = [:]
    /// [capabilities] Where a connector's entry is kept while its tool list is being saved (ToolRuleRecovery.swift).
    /// nil = no recovery (tests that don't ask for it).
    var toolRuleVault: (any ToolRuleVault)?
    /// [load-cache] Where each bot's add-on list is kept between launches (tests pass their own).
    var pluginLists: PluginListCache = .shared
    /// Bound to one signed-in gateway, shared with its launch issue sweep and managed app pages.
    var connectorLists: ConnectorListCache?
    /// Only the most recently opened tool list, scoped to this gateway. Setup and keys never enter this preview.
    var recentTools: (profile: String, at: Date, list: [Toolset], usage: [String: Int]?)?
    private var connectorReads: [String: UUID] = [:]
    // One store belongs to one gateway. Share simultaneous reads from Settings,
    // foreground pages and launch sweeps, but never reuse completed live status.
    private let installedReads = SharedReads<[SkillInfo]>()
    private let officialReads = SharedReads<[OfficialSkill]>()
    private let serverReads = SharedReads<JSONValue>()
    private let statusReads = SharedReads<JSONValue>()
    let toolsetReads = SharedReads<[Toolset]>()
    let pluginChecks = SharedReads<[PluginCheckRow]>()
    private var catalogRevisions: [String: UInt64] = [:]
    private var connectorRevisions: [String: UInt64] = [:]

    func catalogReadKey(_ profile: String) -> String {
        if catalogRevisions[profile] == nil { catalogRevisions[profile] = 0 }
        return "\(catalogRevisions[profile, default: 0])|\(profile)"
    }

    func invalidateAllCatalogReads() {
        for profile in Array(catalogRevisions.keys) { invalidateCatalogReads(profile) }
    }

    /// A follow-up read after a write must start on the new side of the write.
    func invalidateCatalogReads(_ profile: String) {
        catalogRevisions[profile, default: 0] &+= 1
        supersedeConnectorReads(profile)
    }

    func supersedeConnectorReads(_ profile: String) {
        connectorRevisions[profile, default: 0] &+= 1
        connectorReads[profile] = nil
    }

    private func connectorReadKey(_ profile: String) -> String {
        "\(connectorRevisions[profile, default: 0])|\(catalogReadKey(profile))"
    }
    /// [plugin-updates] Coalesces duplicate in-flight `plugins.manage list` reads per profile and serializes
    /// background reads across profiles so a slow backend cannot saturate Hermes's shared RPC pool.
    /// Foreground user-initiated checks (`concurrent: true`) bypass the serial tail while still coalescing per profile
    /// and respecting mutation invalidations.
    @MainActor final class PluginListFlight {
        let id: UInt64
        private var ready = false
        private var permission: CheckedContinuation<Void, Never>?
        var waiters: Set<UUID> = []
        var task: Task<[PluginInfo], Error>!
        init(id: UInt64) { self.id = id }

        func allowStart() {
            ready = true
            permission?.resume()
            permission = nil
        }

        func awaitStart() async {
            if !ready { await withCheckedContinuation { permission = $0 } }
        }
    }
    var pluginListFlights: [String: PluginListFlight] = [:]
    var pluginListTail: Task<Void, Never>?
    var pluginListGeneration: [String: UInt64] = [:]
    var nextPluginListFlightId: UInt64 = 0
    /// [plugin-updates] Recent full plugin lists kept in memory (invalidated on any plugin mutation) so tapping
    /// an available update opens straight away without re-reading every bot.
    var recentPluginLists: [String: (at: Date, list: [PluginInfo])] = [:]
    /// When a `plugins.manage list` read last timed out on this store; cleared once any list read succeeds.
    var pluginListTimedOutAt: Date?
    var pluginListNow: () -> Date = Date.init

    init(client: any GatewayClient) { self.client = client }

    func query(_ profile: String, _ extra: [URLQueryItem] = []) -> [URLQueryItem] {
        extra + [URLQueryItem(name: "profile", value: profile)]
    }

    func json(_ data: Data) throws -> JSONValue { try JSONValue.parseFast(data) }

    private func body(_ value: JSONValue) -> Data? { try? value.encoded() }

    func serial<T: Sendable>(_ profile: String, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tails[profile]
        let task = Task { @MainActor () async throws -> T in
            await previous?.value
            self.invalidateCatalogReads(profile)
            defer { self.invalidateCatalogReads(profile) }
            return try await work()
        }
        tails[profile] = Task { @MainActor in _ = try? await task.value }
        return try await task.value
    }

    // MARK: Skills

    func skills(_ profile: String) async throws -> [SkillInfo] {
        try Task.checkCancellation()
        return try await installedReads.read(catalogReadKey(profile)) { [client, items = query(profile)] in
            try await Self.decodeSkills(client.skillsList(query: items))
        }
    }

    /// [perf] Parsed and mapped off the main thread: the answer lands while the page is being pushed.
    @concurrent nonisolated static func decodeSkills(_ data: Data) async throws -> [SkillInfo] {
        (try JSONValue.parseFast(data).array ?? []).compactMap(skill)
    }

    nonisolated static func skill(_ row: JSONValue) -> SkillInfo? {
        guard let name = RosterText.trimmed(row["name"]) else { return nil }
        let lockedField = row["locked"]?.bool
        return SkillInfo(name: name, description: RosterText.text(row["description"]), category: RosterText.trimmed(row["category"]),
                         enabled: row["enabled"]?.bool ?? true, usage: SkillUsage.read(row["usage"]),
                         provenance: RosterText.trimmed(row["provenance"]), locked: lockedField ?? false,
                         supportsLock: lockedField != nil)
    }

    func officialSkills(_ profile: String) async throws -> [OfficialSkill] {
        try Task.checkCancellation()
        return try await officialReads.read(catalogReadKey(profile)) { [client, items = query(profile)] in
            try await Self.decodeOfficial(client.skillsOfficial(query: items))
        }
    }

    /// [perf] The whole hub catalog, parsed and mapped off the main thread.
    @concurrent nonisolated static func decodeOfficial(_ data: Data) async throws -> [OfficialSkill] {
        (try JSONValue.parseFast(data)["skills"]?.array ?? []).compactMap { row in
            guard let name = RosterText.trimmed(row["name"]), let identifier = RosterText.trimmed(row["identifier"]) else { return nil }
            return OfficialSkill(name: name, description: RosterText.text(row["description"]), identifier: identifier,
                                 category: RosterText.trimmed(row["category"]), installed: row["installed"]?.bool ?? false)
        }
    }

    /// [hub] `GET /api/skills/hub/search?q=`: every configured hub source, deduped by identifier (network-bound; the
    /// gateway gives up on a slow source after 30 s, so the read waits a little longer than that).
    func searchHub(_ query: String, profile: String) async throws -> HubSearchResult {
        let items = self.query(profile, [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "20")])
        let data = try await client.skillsHubSearch(query: items)
        return try Self.decodeHub(data)
    }

    nonisolated static func decodeHub(_ data: Data) throws -> HubSearchResult {
        let value = try JSONValue.parseFast(data)
        var seen = Set<String>()
        let results = (value["results"]?.array ?? []).compactMap { row -> HubSkill? in
            guard let name = RosterText.trimmed(row["name"]), let identifier = RosterText.trimmed(row["identifier"]),
                  seen.insert(identifier).inserted else { return nil }
            return HubSkill(name: name, description: RosterText.text(row["description"]), identifier: identifier,
                            source: RosterText.trimmed(row["source"]) ?? "", trust: RosterText.trimmed(row["trust_level"]) ?? "community",
                            repo: RosterText.trimmed(row["repo"]))
        }
        let installed: Set<String> = Set((value["installed"]?.object ?? [:]).keys)
        return HubSearchResult(results: results, installed: installed)
    }

    func skillContent(_ name: String, profile: String) async throws -> String {
        let value = try json(try await client.skillsContent(query: query(profile, [URLQueryItem(name: "name", value: name)])))
        return RosterText.text(value["content"])
    }

    func setSkill(_ name: String, enabled: Bool, profile: String) async throws {
        if readOnlyGateway { throw BotWriteError(title: String(localized: "Couldn’t Change \(name)"), reason: BotWriteError.readOnlyReason) }
        try await serial(profile) { [client] in
            _ = try await client.setSkillToggle(query: [URLQueryItem(name: "profile", value: profile)],
                                      body: try? JSONValue.object(["name": .string(name), "enabled": .bool(enabled)]).encoded())
        }
    }

    /// Lock/unlock a skill against agent edits (`PUT /api/skills/lock`, Hermes 0.23.4+).
    func setSkillLocked(_ name: String, locked: Bool, profile: String) async throws {
        if readOnlyGateway { throw BotWriteError(title: String(localized: "Couldn’t Change \(name)"), reason: BotWriteError.readOnlyReason) }
        try await serial(profile) { [client] in
            _ = try await client.setSkillLock(query: [URLQueryItem(name: "profile", value: profile)],
                                    body: try? JSONValue.object(["name": .string(name), "locked": .bool(locked)]).encoded())
        }
    }

    /// Hub skills with a newer upstream version (`GET /api/skills/hub/updates`, 120 s timeout).
    func skillUpdates(_ profile: String) async throws -> [SkillHubUpdate] {
        let items = query(profile)
        let data = try await client.skillsHubUpdates(query: items)
        return try Self.decodeSkillUpdates(data)
    }

    nonisolated static func decodeSkillUpdates(_ data: Data) throws -> [SkillHubUpdate] {
        let value = try JSONValue.parseFast(data)
        var seen = Set<String>()
        return (value["updates"]?.array ?? []).compactMap { row -> SkillHubUpdate? in
            guard let name = RosterText.trimmed(row["name"]) else { return nil }
            let identifier = RosterText.trimmed(row["identifier"]) ?? name
            let source = RosterText.trimmed(row["source"]) ?? ""
            guard seen.insert(identifier).inserted else { return nil }
            return SkillHubUpdate(name: name, identifier: identifier, source: source)
        }
    }

    /// `POST /api/skills/hub/update` then polls `/api/actions/{name}/status` until finished.
    func updateSkills(_ profile: String) -> AsyncThrowingStream<ActionStatus, Error> {
        action(profile, action: .update, body: .object([:]))
    }

    /// `POST /api/skills/hub/install {identifier}` then the action's status every 1.2 s until it ends.
    func install(_ identifier: String, profile: String) -> AsyncThrowingStream<ActionStatus, Error> {
        action(profile, action: .install, body: ["identifier": .string(identifier)])
    }

    func uninstall(_ name: String, profile: String) -> AsyncThrowingStream<ActionStatus, Error> {
        action(profile, action: .uninstall, body: ["name": .string(name)])
    }

    private func action(_ profile: String, action: HermesSkillAction, body: JSONValue) -> AsyncThrowingStream<ActionStatus, Error> {
        let client = self.client, interval = pollInterval, readOnly = readOnlyGateway
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    if readOnly { throw BotWriteError(title: "", reason: BotWriteError.readOnlyReason) }
                    self.invalidateCatalogReads(profile)
                    defer { self.invalidateCatalogReads(profile) }
                    let started = try JSONValue.parse(try await client.runSkillAction(action, query: [URLQueryItem(name: "profile", value: profile)],
                                                                              body: try? body.encoded()))
                    guard let name = RosterText.trimmed(started["name"]) else { throw HTTPError(status: 500, body: "no action name") }
                    while !Task.isCancelled {
                        let raw = try await client.actionStatus(name, query: [URLQueryItem(name: "lines", value: "200"), URLQueryItem(name: "profile", value: profile)])
                        let status = Self.status(try JSONValue.parse(raw), name: name)
                        continuation.yield(status)
                        if !status.running { break }
                        try await Task.sleep(for: interval)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated static func status(_ value: JSONValue, name: String) -> ActionStatus {
        ActionStatus(name: RosterText.trimmed(value["name"]) ?? name, running: value["running"]?.bool ?? false,
                     exitCode: value["exit_code"]?.int, lines: (value["lines"]?.array ?? []).map { RosterText.text($0) })
    }

    /// The security scan refused the install (`parseInstallBlocked`, `V/store/hub-actions.ts:201-222`).
    nonisolated static func installBlocked(_ lines: [String]) -> (findings: Int, unverified: Bool)? {
        let text = lines.joined(separator: "\n")
        let current = JSRegex(#"Not installed:\s+the security scan found\s+(?:(\d+)\s+)?high-risk\s+pattern"#, "i")
        if let match = current.exec(text) {
            let unverified = JSRegex(#"never installs\s+unverified"#, "i").test(text)
            return (Int(match.groups[1]) ?? 0, unverified)
        }
        let legacy = JSRegex(#"Installation blocked:.*?\(([a-z_-]+) source \+ ([a-z_]+) verdict, (\d+) findings?\)"#, "i")
        guard let match = legacy.exec(text) else { return nil }
        return (Int(match.groups[3]) ?? 0, match.groups[1] != "official")
    }

    /// "The security scan flagged 2 items to review and the skill comes from an unverified source. Read the scan…"
    nonisolated static func blockedMessage(findings: Int, unverified: Bool) -> String {
        let what = findings > 0 ? String(localized: "\(findings) items") : String(localized: "risky patterns")
        return unverified ? String(localized: "The security scan flagged \(what) to review and the skill comes from an unverified source. Read the scan before deciding whether to trust the author.") : String(localized: "The security scan flagged \(what) to review. Read the scan before deciding whether to trust the author.")
    }

    // MARK: Connectors

    func mcpServers(_ profile: String) async throws -> [McpServer] {
        await recoverConnectors(profile)   // a tool-list save cut off half way: put the connector back first
        try Task.checkCancellation()
        let read = UUID()
        connectorReads[profile] = read
        let value = try await serverReads.read(connectorReadKey(profile)) { [client] in
            try await client.mcpServersList(profile: profile)
        }
        let servers: [McpServer] = (value["servers"]?.array ?? []).compactMap { row in
            guard let name = RosterText.trimmed(row["name"]) else { return nil }
            return McpServer(name: name, transport: RosterText.text(row["transport"]), enabled: row["enabled"]?.bool ?? true,
                             source: RosterText.trimmed(row["source"]) ?? "config", plugin: RosterText.trimmed(row["plugin"]),
                             status: nil, tools: nil, auth: RosterText.trimmed(row["auth"]), oauthTokensPresent: row["oauth_tokens_present"]?.bool,
                             url: RosterText.trimmed(row["url"]), command: RosterText.trimmed(row["command"]),
                             hasHeaders: !(row["headers"]?.object ?? [:]).isEmpty || RosterText.trimmed(row["auth"]) == "header",
                             description: RosterText.trimmed(row["description"]))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if !Task.isCancelled, connectorReads[profile] == read {
            connectorLists?.save(servers: servers, profile: profile)
        }
        return servers
    }

    func mcpStatus(_ profile: String) async throws -> [String: (status: String, tools: Int)] {
        try Task.checkCancellation()
        let value = try await statusReads.read(connectorReadKey(profile)) { [client] in
            try await client.mcpServersStatus(profile: profile)
        }
        var out: [String: (status: String, tools: Int)] = [:]
        for row in value["servers"]?.array ?? [] {
            guard let name = RosterText.trimmed(row["name"]) else { continue }
            out[name] = (RosterText.trimmed(row["status"]) ?? "configured", RosterText.count(row["tools"]) ?? 0)
        }
        return out
    }

    /// The one-key route, then `reload.mcp {"confirm": true}` (no `profile`: `ReloadMcpParams` has none).
    func setMcp(_ name: String, enabled: Bool, profile: String) async throws {
        if readOnlyGateway { throw BotWriteError(title: String(localized: "Couldn’t Change \(name)"), reason: BotWriteError.readOnlyReason) }
        try await serial(profile) { [client] in
            try await client.setMcpServerEnabled(name, query: [URLQueryItem(name: "profile", value: profile)],
                                                 body: try? JSONValue.object(["enabled": .bool(enabled)]).encoded())
            _ = try? await client.reloadMcp()
        }
    }

    /// The gateway's `detail` from an HTTP error body, else plain words.
    nonisolated static func detail(_ error: Error) -> String {
        if let http = error as? HTTPError {
            if let body = http.body, let data = body.data(using: .utf8), let value = try? JSONValue.parse(data),
               let detail = RosterText.trimmed(value["detail"]) { return detail }
            return http.status == 404 ? String(localized: "Your gateway doesn’t know this one.") : http.plainWords
        }
        if let rpc = error as? RPCError { return rpc.plainReason }
        if let transport = PagesREST.transportReason(error) { return transport }   // can't reach the gateway (verify round 2)
        return (error as? LocalizedError)?.errorDescription ?? String(localized: "Something went wrong. Try again.")
    }
}

/// Display-only connector summaries. Never persist server URLs, commands, authentication, live status,
/// account identifiers, access rules or the gateway's installation templates. PagesCache purges the files
/// on sign-out. The owner check also rejects outstanding reads that finish after that purge.
@MainActor final class ConnectorListCache {
    private let directory: URL
    private let current: () -> Bool
    private let now: () -> Date

    init(account: GatewayAccount, root: URL = PagesCache.root, now: @escaping () -> Date = Date.init,
         current: @escaping () -> Bool) {
        directory = PagesCache.directory(for: account, root: root)
        self.current = current
        self.now = now
    }

    private nonisolated struct Server: Codable, Sendable {
        let name: String
        let enabled: Bool
        let fromPlugin: Bool
    }

    private nonisolated struct App: Codable, Sendable {
        let slug: String
        let enabled: Bool
        let connected: Bool
    }

    private func url(_ kind: String, _ profile: String) -> URL {
        directory.appending(path: "connectors-\(kind)-\(RosterDisk.accountKey(id: profile)).json")
    }

    private func save<T: Codable & Sendable>(_ rows: [T], to file: URL) {
        guard current() else { return }
        let snapshot = PagesCached(at: (now().timeIntervalSince1970 * 1000).rounded(.down), value: rows)
        PagesCache.write(snapshot, to: file, maxBytes: 128 * 1024)
    }

    private func seed<T: Codable & Sendable>(_ type: T.Type, at file: URL) -> [T]? {
        guard current(), let saved = PagesCache.read(PagesCached<[T]>.self, file) else { return nil }
        let age = now().timeIntervalSince1970 - saved.at / 1000
        return age >= 0 && age < 24 * 3600 ? saved.value : nil
    }

    func save(servers: [McpServer], profile: String) {
        save(servers.map { Server(name: $0.name, enabled: $0.enabled, fromPlugin: $0.source == "plugin") },
             to: url("servers", profile))
    }

    func servers(profile: String) -> [McpServer]? {
        seed(Server.self, at: url("servers", profile))?.map {
            McpServer(name: $0.name, transport: "", enabled: $0.enabled, source: $0.fromPlugin ? "plugin" : "config",
                      plugin: nil, status: nil, tools: nil)
        }
    }

    func save(apps: [ManagedApp], profile: String) {
        save(apps.filter(\.isMine).map { App(slug: $0.slug, enabled: $0.enabled, connected: $0.connected) },
             to: url("managed", profile))
    }

    func managed(profile: String) -> [ConnectorListRow]? {
        seed(App.self, at: url("managed", profile))?.map {
            ConnectorListRow(connector: $0.slug, enabled: $0.enabled, connected: $0.connected, connectionStatus: "unknown",
                             statusReason: nil, gatewayDisabledTools: [])
        }
    }

    func forgetManaged(profile: String) {
        guard current() else { return }
        let file = url("managed", profile)
        PagesCache.writer.async { try? FileManager.default.removeItem(at: file) }
    }
}
