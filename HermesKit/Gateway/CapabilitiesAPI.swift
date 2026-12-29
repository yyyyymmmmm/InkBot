// [gateway-api] Capabilities domain: skills, MCP servers, tools/actions, plugins and raw config — the calls the
// capabilities stream makes (`CapabilitiesStore`, `CapabilitiesStore+More`). Wire names and paths stay in
// `HermesMethod` / `HermesPath`; stores call these helpers. REST is scoped with `?profile=`, RPC with a `profile`
// param; only the params each method lists are sent (unknown keys are refused with 4000).

import Foundation

/// Long-running gateway actions whose progress the app polls (`/api/actions/{name}/status`).
nonisolated enum HermesSkillAction: Sendable {
    case update, install, uninstall
    var path: String {
        switch self {
        case .update: return HermesPath.skillsHubUpdate
        case .install: return HermesPath.skillsHubInstall
        case .uninstall: return HermesPath.skillsHubUninstall
        }
    }
}

extension GatewayClient {
    // MARK: Skills (REST)

    func skillsList(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.skills, query: query, body: nil)
    }
    func skillsOfficial(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.skillsHubOfficial, query: query, body: nil)
    }
    func skillsHubSearch(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.skillsHubSearch, query: query, body: nil, timeout: 45)
    }
    func skillsContent(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.skillsContent, query: query, body: nil)
    }
    func skillsHubUpdates(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.skillsHubUpdates, query: query, body: nil, timeout: 120)
    }
    func setSkillToggle(query: [URLQueryItem], body: Data?) async throws {
        _ = try await rest("PUT", HermesPath.skillsToggle, query: query, body: body)
    }
    func setSkillLock(query: [URLQueryItem], body: Data?) async throws {
        _ = try await rest("PUT", HermesPath.skillsLock, query: query, body: body)
    }
    func runSkillAction(_ action: HermesSkillAction, query: [URLQueryItem], body: Data?) async throws -> Data {
        try await rest("POST", action.path, query: query, body: body)
    }

    // MARK: Actions, toolsets, config (REST)

    func actionStatus(_ name: String, query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.actionStatus(name), query: query, body: nil)
    }
    func toolsetPostSetup(_ toolset: String, query: [URLQueryItem], body: Data?) async throws -> Data {
        try await rest("POST", HermesPath.toolsetPostSetup(toolset), query: query, body: body)
    }
    func config(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.config, query: query, body: nil)
    }
    func logs(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", HermesPath.logs, query: query, body: nil)
    }
    func setMcpServerEnabled(_ name: String, query: [URLQueryItem], body: Data?) async throws {
        _ = try await rest("PUT", HermesPath.mcpServerEnabled(name), query: query, body: body)
    }

    // MARK: MCP servers (RPC)

    func reloadMcp() async throws {
        _ = try await call(HermesMethod.reloadMcp, ["confirm": true], timeout: .seconds(30))
    }
    func mcpServersList(profile: String) async throws -> JSONValue {
        try await call(HermesMethod.mcpServersList, ["profile": .string(profile)], timeout: .seconds(30))
    }
    func mcpServersStatus(profile: String) async throws -> JSONValue {
        try await call(HermesMethod.mcpServersStatus, ["profile": .string(profile)], timeout: .seconds(30))
    }
    func mcpServersAdd(_ params: JSONValue) async throws {
        _ = try await call(HermesMethod.mcpServersAdd, params, timeout: .seconds(30))
    }
    func mcpServersRemove(profile: String, name: String) async throws {
        _ = try await call(HermesMethod.mcpServersRemove, ["profile": .string(profile), "name": .string(name)], timeout: .seconds(30))
    }
    func mcpServersProbe(_ params: JSONValue) async throws -> JSONValue {
        try await call(HermesMethod.mcpServersProbe, params, timeout: .seconds(60))
    }
    func mcpOAuthStart(profile: String, name: String, redirect: String) async throws -> JSONValue {
        try await call(HermesMethod.mcpOAuthStart, ["profile": .string(profile), "name": .string(name),
                                                    "client_redirect_uri": .string(redirect)], timeout: .seconds(30))
    }
    func mcpOAuthCallback(_ params: JSONValue) async throws {
        _ = try await call(HermesMethod.mcpOAuthCallback, params, timeout: .seconds(30))
    }
    func mcpOAuthPoll(profile: String, name: String, session: String) async throws -> JSONValue {
        try await call(HermesMethod.mcpOAuthPoll, ["profile": .string(profile), "name": .string(name),
                                                   "session_id": .string(session)], timeout: .seconds(10))
    }
    func mcpOAuthCancel(profile: String, name: String, session: String) async throws {
        _ = try await call(HermesMethod.mcpOAuthCancel, ["profile": .string(profile), "name": .string(name),
                                                         "session_id": .string(session)], timeout: .seconds(10))
    }

    // MARK: Plugins (RPC)

    func managePlugins(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(HermesMethod.pluginsManage, params, timeout: timeout)
    }

    /// Probe only the installed plugin, not native discovery. `secure` would
    /// start a listener and must not be used for a settings-page status read.
    func routesPluginResponds() async throws -> Bool {
        let reply = try await call(GatewayDiscovery.pluginMethod, .object([:]), timeout: .seconds(5))
        return reply["version"] == .number(1)
    }
}
