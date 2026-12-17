// [gateway-api] Settings & auth domain: the REST routes behind Settings' gateway pages (`GatewaySettingsAPI`), the
// vault RPC they use, and the sign-in/session paths `GatewayAuth` and `SignInFlows` speak. Feature code calls these
// helpers; the wire names and paths live in `SettingsAuthMethod` / `SettingsAuthPath` below.
// REST responses are parsed the same way the former `GatewaySettingsAPI.json` helper did: an empty body is `{}`,
// anything else goes through `JSONValue.parseFast`; a JSON body is encoded before the call.

import Foundation

/// Wire names owned by the settings/auth domain.
nonisolated enum SettingsAuthMethod {
    static let vaultUpdate = "vault.update"
}

/// REST paths owned by the settings/auth domain (`?profile=` and other query items are built by callers).
nonisolated enum SettingsAuthPath {
    /// Route prefix used by the auth layer to spot gateway API routes (`GatewayAuth`).
    static let apiPrefix = "/api/"

    // Config & filesystem
    static let config = "/api/config"
    static let configSchema = "/api/config/schema"
    static let configDefaults = "/api/config/defaults"
    static let configIssues = "/api/config/issues"
    static let fsList = "/api/fs/list"

    // Env keys
    static let env = "/api/env"
    static let envReveal = "/api/env/reveal"

    // Models
    static let modelInfo = "/api/model/info"
    static let modelOptions = "/api/model/options"
    static let modelAuxiliary = "/api/model/auxiliary"
    static let modelSet = "/api/model/set"
    static let modelMoa = "/api/model/moa"

    // Delegation routing & presets
    static let delegationRouting = "/api/delegation/routing"
    static let delegationBackend = "/api/delegation/backend"
    static let delegationModelMap = "/api/delegation/backends/model_map"
    static let delegationProfileRoutes = "/api/delegation/backends/profile_routes"
    static let delegationPresets = "/api/plugins/advanced-delegation/presets"

    // Providers: OAuth, credential pools, custom endpoints
    static let providersOAuth = "/api/providers/oauth"
    static let providersOAuthSessions = "/api/providers/oauth/sessions"
    static let credentialsPool = "/api/credentials/pool"
    static let customEndpoints = "/api/providers/custom-endpoints"
    static let customEndpointsValidate = "/api/providers/custom-endpoints/validate"

    // Auth & status (`GatewayAuth`, `SignInFlows`)
    static let status = "/api/status"
    static let authProviders = "/api/auth/providers"
    static let authMe = "/api/auth/me"
    static let authWsTicket = "/api/auth/ws-ticket"
    static let authPasswordLogin = "/auth/password-login"
    static let authLogout = "/auth/logout"
    static let authNativeToken = "/auth/native/token"
    static let authNativeRefresh = "/auth/native/refresh"

    // MARK: Parameterised paths

    static func oauthProvider(_ id: String) -> String {
        providersOAuth + "/" + HistoryRequest.encodePathSegment(id)
    }
    static func oauthLoginStart(_ id: String) -> String { oauthProvider(id) + "/start" }
    static func oauthLoginPoll(_ id: String, sessionId: String) -> String {
        oauthProvider(id) + "/poll/" + HistoryRequest.encodePathSegment(sessionId)
    }
    static func oauthLoginSubmit(_ id: String) -> String { oauthProvider(id) + "/submit" }
    static func oauthSession(_ sessionId: String) -> String {
        providersOAuthSessions + "/" + HistoryRequest.encodePathSegment(sessionId)
    }
    static func credentialPoolEntry(provider: String, index: Int) -> String {
        credentialsPool + "/" + HistoryRequest.encodePathSegment(provider) + "/\(index)"
    }
    static func customEndpoint(_ id: String) -> String {
        customEndpoints + "/" + HistoryRequest.encodePathSegment(id)
    }
    static func customEndpointActivate(_ id: String) -> String { customEndpoint(id) + "/activate" }
}

extension GatewayClient {
    // MARK: Config

    /// `GET /api/config` — the config record (defaults filled in).
    func settingsConfig(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.config, query: query)
    }

    /// `GET /api/fs/list?path=…` — the folder listing used to check a folder on the gateway computer.
    func settingsFsList(path: String) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.fsList, query: [URLQueryItem(name: "path", value: path)])
    }

    /// `GET /api/config/schema` — the config field schema.
    func settingsConfigSchema(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.configSchema, query: query)
    }

    /// `GET /api/config/defaults` — Hermes' defaults.
    func settingsConfigDefaults(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.configDefaults, query: query)
    }

    /// `PUT /api/config {config: patch}` — a sparse patch (deep-merged).
    func settingsConfigSave(_ patch: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.config, query: query, body: ["config": patch])
    }

    /// `GET /api/config/issues` — startup `config.yaml` warnings/errors.
    func settingsConfigIssues(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.configIssues, query: query)
    }

    // MARK: Env keys

    /// `GET /api/env` — keys, redacted.
    func settingsEnv(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.env, query: query)
    }

    /// `PUT /api/env {key, value}`.
    func settingsSetEnv(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.env, query: query, body: body)
    }

    /// `DELETE /api/env {key}`.
    func settingsDeleteEnv(key: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("DELETE", SettingsAuthPath.env, query: query, body: ["key": .string(key)])
    }

    /// `POST /api/env/reveal {key}` — one key's value (rate limited, audited).
    func settingsRevealEnv(key: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.envReveal, query: query, body: ["key": .string(key)])
    }

    // MARK: Models

    /// `GET /api/model/info`.
    func settingsModelInfo(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.modelInfo, query: query)
    }

    /// `GET /api/model/options?explicit_only=1` — the provider/model catalog for one profile.
    func settingsModelOptions(profileQuery: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.modelOptions,
                               query: [URLQueryItem(name: "explicit_only", value: "1")] + profileQuery)
    }

    /// `GET /api/model/auxiliary`.
    func settingsModelAuxiliary(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.modelAuxiliary, query: query)
    }

    /// `POST /api/model/set`.
    func settingsSetModel(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.modelSet, query: query, body: body)
    }

    /// `GET /api/model/moa`.
    func settingsModelMoa(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.modelMoa, query: query)
    }

    /// `PUT /api/model/moa`.
    func settingsSaveModelMoa(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.modelMoa, query: query, body: body)
    }

    // MARK: Delegation routing & presets

    /// `GET /api/delegation/routing`.
    func settingsDelegationRouting(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.delegationRouting, query: query)
    }

    /// `PUT /api/delegation/backend {backend}`.
    func settingsSelectDelegationBackend(_ backend: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.delegationBackend, query: query, body: ["backend": .string(backend)])
    }

    /// `PUT /api/delegation/backends/model_map`.
    func settingsSaveDelegationModelRoutes(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.delegationModelMap, query: query, body: body)
    }

    /// `PUT /api/delegation/backends/profile_routes`.
    func settingsSaveDelegationProfileRoutes(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("PUT", SettingsAuthPath.delegationProfileRoutes, query: query, body: body)
    }

    /// `GET /api/plugins/advanced-delegation/presets`.
    func settingsDelegationPresets(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.delegationPresets, query: query)
    }

    /// `POST /api/plugins/advanced-delegation/presets` — one preset action (`save` / `use` / `rename` / `delete`).
    func settingsPostDelegationPreset(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.delegationPresets, query: query, body: body)
    }

    // MARK: Provider sign-ins

    /// `GET /api/providers/oauth`.
    func settingsOAuthProviders(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.providersOAuth, query: query)
    }

    /// [v0.23.6] `POST /api/providers/oauth/{id}/start` — initiate a browser/PKCE or device-code sign-in.
    func settingsStartOAuthLogin(_ id: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.oauthLoginStart(id), query: query, body: .object([:]))
    }

    /// [v0.23.6] `GET /api/providers/oauth/{id}/poll/{session_id}` — poll a pending OAuth session.
    func settingsPollOAuthLogin(_ id: String, sessionId: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.oauthLoginPoll(id, sessionId: sessionId), query: query)
    }

    /// [v0.23.6] `POST /api/providers/oauth/{id}/submit` — submit a pasted PKCE code or callback URL.
    func settingsSubmitOAuthCode(_ id: String, sessionId: String, code: String,
                                 query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.oauthLoginSubmit(id), query: query,
                               body: .object(["session_id": .string(sessionId), "code": .string(code)]))
    }

    /// [v0.23.6] `DELETE /api/providers/oauth/sessions/{session_id}` — cancel a pending OAuth session.
    func settingsCancelOAuthLogin(sessionId: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("DELETE", SettingsAuthPath.oauthSession(sessionId), query: query)
    }

    /// [provider-add] [v0.23.6] `DELETE /api/providers/oauth/{id}?mode=…&sub=…` — sign out of a provider.
    func settingsSignOutOAuthProvider(_ id: String, mode: String?, sub: String?,
                                      query: [URLQueryItem]) async throws -> JSONValue {
        var query = query
        if let mode, !mode.isEmpty { query.append(URLQueryItem(name: "mode", value: mode)) }
        if let sub, !sub.isEmpty { query.append(URLQueryItem(name: "sub", value: sub)) }
        return try await settingsJSON("DELETE", SettingsAuthPath.oauthProvider(id), query: query)
    }

    // MARK: Credential pools

    /// `GET /api/credentials/pool`.
    func settingsCredentialPools(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.credentialsPool, query: query)
    }

    /// `POST /api/credentials/pool` — add one pooled key.
    func settingsAddCredentialPoolKey(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.credentialsPool, query: query, body: body)
    }

    /// `DELETE /api/credentials/pool/{provider}/{index}` — remove one pooled key.
    func settingsRemoveCredentialPoolEntry(provider: String, index: Int,
                                           query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("DELETE", SettingsAuthPath.credentialPoolEntry(provider: provider, index: index), query: query)
    }

    // MARK: Custom endpoints

    /// `GET /api/providers/custom-endpoints`.
    func settingsCustomProviders(query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("GET", SettingsAuthPath.customEndpoints, query: query)
    }

    /// `POST /api/providers/custom-endpoints` — adds or edits one.
    func settingsSaveCustomProvider(_ body: JSONValue, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.customEndpoints, query: query, body: body)
    }

    /// `POST /api/providers/custom-endpoints/validate` — checks a draft (no `?profile=` on this route).
    func settingsValidateCustomProvider(_ body: JSONValue) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.customEndpointsValidate, body: body)
    }

    /// `POST /api/providers/custom-endpoints/{id}/activate` — makes it the gateway's default model.
    func settingsActivateCustomProvider(_ id: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("POST", SettingsAuthPath.customEndpointActivate(id), query: query)
    }

    /// `DELETE /api/providers/custom-endpoints/{id}`.
    func settingsDeleteCustomProvider(_ id: String, query: [URLQueryItem]) async throws -> JSONValue {
        try await settingsJSON("DELETE", SettingsAuthPath.customEndpoint(id), query: query)
    }

    // MARK: RPC

    /// One settings RPC call (vault, billing) with the settings pages' 30 s timeout.
    func settingsRPC(_ method: String, _ params: JSONValue, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(method, params, timeout: timeout)
    }
}

private extension GatewayClient {
    /// Shared REST plumbing for settings: JSON body out, parsed JSON back; an empty answer is `{}`.
    func settingsJSON(_ method: String, _ path: String, query: [URLQueryItem] = [],
                      body: JSONValue? = nil) async throws -> JSONValue {
        let data = try await rest(method, path, query: query, body: try body?.encoded())
        if data.isEmpty { return .object([:]) }
        return try JSONValue.parseFast(data)
    }
}
