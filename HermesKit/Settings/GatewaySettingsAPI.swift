// The gateway calls behind Settings' gateway pages, exactly as the web app makes them (`vendor/.../api/config.ts`,
// `api/models.ts`, `settings/vault-settings.tsx`, `settings/billing/api.ts`):
//   GET  /api/config            the record (defaults filled in)        GET /api/config/schema    the field schema
//   GET  /api/config/defaults   Hermes' defaults                        PUT /api/config {config}  a sparse patch (deep-merged)
//   GET  /api/env               keys, redacted                          PUT /api/env {key,value}  DELETE /api/env {key}
//   POST /api/env/reveal {key}  one key's value (rate limited, audited)
//   GET  /api/model/info, /api/model/options, /api/model/auxiliary, /api/model/moa;  POST /api/model/set;  PUT /api/model/moa
//        (each with `?profile=` for one bot's own, as the desktop app scopes them; every Hermes with `profiles.list` takes it)
//   GET  /api/providers/oauth   provider sign-ins          DELETE /api/providers/oauth/{id}   [provider-add] sign out of one
//   GET  /api/credentials/pool  multi-account pools        POST/DELETE /api/credentials/pool  [credential-pool] add/remove pooled keys
//   GET/POST /api/providers/custom-endpoints (+ /validate, /{id}/activate, DELETE /{id})   your own providers
//   RPC  vault.list / vault.add / vault.remove / vault.sources / vault.source.set / vault.unlock / vault.lock, billing.state
// Nothing here logs a value: only which call failed and its status.

import Foundation

nonisolated struct GatewaySettingsAPI: Sendable {
    let client: any GatewayClient
    /// [talk] One bot's own settings (`?profile=`, which Hermes' config and model routes take): the iPhone-voice notice's
    /// Fix… opens that bot's Text to Speech page (docs/spec/3x-talk.md §7.7), and a bot's Default Model is its own.
    /// nil: the gateway's own settings.
    var profile: String? = nil

    init(client: any GatewayClient, profile: String? = nil) {
        self.client = client
        self.profile = profile
    }

    private var profileQuery: [URLQueryItem] { VoiceWire.profileQuery(profile) }

    // MARK: Config

    func config() async throws -> JSONValue { try await client.settingsConfig(query: profileQuery) }

    /// Is `path` a folder on the gateway computer (`GET /api/fs/list`: an `entries` array and no `error`)? [settings]
    func folderExists(_ path: String) async throws -> Bool {
        DefaultProjectFolder.isFolder(try await client.settingsFsList(path: path))
    }
    func schema() async throws -> [String: ConfigFieldSchema] { ConfigFieldSchema.fields(try await client.settingsConfigSchema(query: profileQuery)) }
    func defaults() async throws -> JSONValue { try await client.settingsConfigDefaults(query: profileQuery) }

    /// `PUT /api/config` with `{config: patch}`. A gateway answer without `ok: true` is a refusal.
    func saveConfig(_ patch: JSONValue) async throws {
        let answer = try await client.settingsConfigSave(patch, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        // [talk] Live voice keeps the voice settings for a minute: a save is read again at once.
        VoiceGateway.forgetConfig()
    }

    // MARK: Keys

    func env() async throws -> [EnvVarInfo] { EnvVarInfo.list(try await client.settingsEnv(query: profileQuery)) }

    func setEnv(_ key: String, value: String, providerSetup: Bool = false) async throws {
        var body: [String: JSONValue] = ["key": .string(key), "value": .string(value)]
        if providerSetup { body["provider_setup"] = true }
        let answer = try await client.settingsSetEnv(.object(body), query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
    }

    func deleteEnv(_ key: String) async throws {
        let answer = try await client.settingsDeleteEnv(key: key, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
    }

    /// The real value: shown, never stored or logged.
    func revealEnv(_ key: String) async throws -> String {
        try await client.settingsRevealEnv(key: key, query: profileQuery)["value"]?.string ?? ""
    }

    // MARK: Models

    func modelInfo() async throws -> JSONValue { try await client.settingsModelInfo(query: profileQuery) }

    func modelOptions() async throws -> [ModelProviderOption] {
        let answer = try await client.settingsModelOptions(profileQuery: profileQuery)
        return (answer["providers"]?.array ?? []).compactMap(ModelProviderOption.init)
    }

    /// [sidebar-usage] The same catalog as the chat's model menu reads it (`model.options`): each row's plan usage and
    /// limits too, with no chat open. The gateway answers from what it last heard and asks the providers again behind
    /// the read, so a second read a few seconds on often knows more (`UsageLimitsModel.worthAskingAgain`).
    func modelCatalog(refreshQuota: Bool = false) async throws -> ModelOptions {
        try await ModelCatalogCache.shared.fetchSettingsCatalog(client: client, profile: profile,
                                                               refreshQuota: refreshQuota, query: profileQuery)
    }

    func auxiliary() async throws -> [AuxiliaryAssignment] {
        try await client.settingsModelAuxiliary(query: profileQuery)["tasks"]?.array?.compactMap(AuxiliaryAssignment.init) ?? []
    }

    /// `POST /api/model/set`. A `confirm_required` answer throws `.confirm(message)`; send again with `confirm: true`.
    @discardableResult
    func setModel(scope: String, provider: String, model: String, task: String? = nil, baseURL: String? = nil,
                  confirm: Bool = false) async throws -> JSONValue {
        var body: [String: JSONValue] = ["scope": .string(scope), "provider": .string(provider), "model": .string(model)]
        if let task { body["task"] = .string(task) }
        if let baseURL, !baseURL.isEmpty { body["base_url"] = .string(baseURL) }
        if confirm { body["confirm_expensive_model"] = true }
        let answer = try await client.settingsSetModel(.object(body), query: profileQuery)
        if answer["confirm_required"]?.bool == true {
            throw ModelSetError.confirm(ModelSwitchWording.plain(answer["confirm_message"]?.string ?? String(localized: "This model costs more than most. Use it anyway?")))
        }
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return answer
    }

    func moa() async throws -> JSONValue { try await client.settingsModelMoa(query: profileQuery) }

    func saveMoa(_ body: JSONValue) async throws -> JSONValue {
        let answer = try await client.settingsSaveModelMoa(body, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return answer
    }

    private static func checkRefused(_ answer: JSONValue) throws {
        if answer["ok"]?.bool == false {
            if let message = RosterText.trimmed(answer["error"]) ?? RosterText.trimmed(answer["detail"]) ?? RosterText.trimmed(answer["message"]) {
                throw SettingsSaveError.message(message)
            }
            throw SettingsSaveError.refused
        }
    }

    // MARK: Delegation routing (`DelegationRouting.swift`, `?profile=` scoped)

    func delegationRouting() async throws -> DelegationRoutingState {
        DelegationRoutingState(routingJSON: try await client.settingsDelegationRouting(query: profileQuery))
    }

    @discardableResult
    func selectDelegationBackend(_ backend: String) async throws -> String {
        let normalized = DelegationMode.normalized(backend)
        let answer = try await client.settingsSelectDelegationBackend(normalized, query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationMode.normalized(answer["backend"]?.string ?? normalized)
    }

    @discardableResult
    func saveDelegationModelRoutes(_ map: DelegationModelMap) async throws -> DelegationModelMap {
        let answer = try await client.settingsSaveDelegationModelRoutes(map.wireJSON(includeOriginalName: true), query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationModelMap(answer[DelegationMode.modelMap])
    }

    @discardableResult
    func saveDelegationProfileRoutes(_ routes: DelegationProfileRoutes) async throws -> DelegationProfileRoutes {
        let answer = try await client.settingsSaveDelegationProfileRoutes(routes.wireJSON, query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationProfileRoutes(answer[DelegationMode.profileRoutes])
    }

    // MARK: Advanced Delegation presets (`/api/plugins/advanced-delegation/presets`, `?profile=` scoped)

    func delegationPresets() async throws -> DelegationPresetsState {
        DelegationPresetsState(try await client.settingsDelegationPresets(query: profileQuery))
    }

    @discardableResult
    func saveDelegationPreset(_ name: String, overwrite: Bool = false) async throws -> DelegationPresetsState {
        let answer = try await client.settingsPostDelegationPreset(
            ["action": "save", "name": .string(name), "overwrite": .bool(overwrite)], query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationPresetsState(answer)
    }

    @discardableResult
    func useDelegationPreset(_ name: String) async throws -> DelegationPresetsState {
        let answer = try await client.settingsPostDelegationPreset(
            ["action": "use", "name": .string(name)], query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationPresetsState(answer)
    }

    @discardableResult
    func renameDelegationPreset(from name: String, to newName: String) async throws -> DelegationPresetsState {
        let answer = try await client.settingsPostDelegationPreset(
            ["action": "rename", "name": .string(name), "new_name": .string(newName)], query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationPresetsState(answer)
    }

    @discardableResult
    func deleteDelegationPreset(_ name: String) async throws -> DelegationPresetsState {
        let answer = try await client.settingsPostDelegationPreset(
            ["action": "delete", "name": .string(name)], query: profileQuery)
        try Self.checkRefused(answer)
        return DelegationPresetsState(answer)
    }

    // MARK: Provider sign-ins

    func oauthProviders() async throws -> [OAuthProviderRow] {
        try await client.settingsOAuthProviders(query: profileQuery)["providers"]?.array?.compactMap(OAuthProviderRow.init) ?? []
    }

    /// [v0.23.6] Initiate an OAuth browser/PKCE or device-code sign-in (`POST /api/providers/oauth/{id}/start`).
    func startOAuthLogin(_ id: String) async throws -> OAuthStartSession {
        let answer = try await client.settingsStartOAuthLogin(id, query: profileQuery)
        guard let session = OAuthStartSession(answer) else { throw SettingsSaveError.refused }
        return session
    }

    /// [v0.23.6] Poll a pending OAuth session (`GET /api/providers/oauth/{id}/poll/{session_id}`).
    func pollOAuthLogin(_ id: String, sessionId: String) async throws -> OAuthPollResult {
        let answer = try await client.settingsPollOAuthLogin(id, sessionId: sessionId, query: profileQuery)
        return OAuthPollResult(answer)
    }

    /// [v0.23.6] Submit a pasted PKCE authorization code or callback URL (`POST /api/providers/oauth/{id}/submit`).
    func submitOAuthCode(_ id: String, sessionId: String, code: String) async throws -> OAuthPollResult {
        let answer = try await client.settingsSubmitOAuthCode(id, sessionId: sessionId, code: code, query: profileQuery)
        return OAuthPollResult(answer)
    }

    /// [v0.23.6] Cancel a pending OAuth session (`DELETE /api/providers/oauth/sessions/{session_id}`).
    func cancelOAuthLogin(sessionId: String) async {
        _ = try? await client.settingsCancelOAuthLogin(sessionId: sessionId, query: profileQuery)
    }

    /// [provider-add] [v0.23.6] Signs the gateway out of a provider (`DELETE /api/providers/oauth/{id}`), optionally
    /// passing `mode` (`"sign_out"` keeps the grant; `"disconnect"` revokes it) and `sub` (specific account).
    @discardableResult
    func signOutOAuthProvider(_ id: String, mode: String? = nil, sub: String? = nil) async throws -> OAuthDisconnectResult {
        let answer = try await client.settingsSignOutOAuthProvider(id, mode: mode, sub: sub, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return OAuthDisconnectResult(answer, fallbackProvider: id, fallbackMode: mode ?? "disconnect")
    }

    // MARK: Credential pools (`CredentialPool.swift`)

    func credentialPools() async throws -> [CredentialPoolProvider] {
        CredentialPoolProvider.list(try await client.settingsCredentialPools(query: profileQuery))
    }

    @discardableResult
    func addCredentialPoolKey(provider: String, apiKey: String, label: String? = nil) async throws -> CredentialPoolAddResult {
        var body: [String: JSONValue] = [
            "provider": .string(provider),
            "api_key": .string(apiKey),
        ]
        if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["label"] = .string(label.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let answer = try await client.settingsAddCredentialPoolKey(.object(body), query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return CredentialPoolAddResult(answer)
    }

    @discardableResult
    func removeCredentialPoolEntry(provider: String, index: Int) async throws -> CredentialPoolRemoveResult {
        let answer = try await client.settingsRemoveCredentialPoolEntry(provider: provider, index: index, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return CredentialPoolRemoveResult(answer)
    }

    // MARK: Your own providers (`CustomProviders.swift`)

    func customProviders() async throws -> [CustomProvider] {
        CustomProvider.list(try await client.settingsCustomProviders(query: profileQuery))
    }

    /// Adds or edits one; answers the list as it now stands.
    func saveCustomProvider(_ draft: CustomProviderDraft) async throws -> [CustomProvider] {
        let answer = try await client.settingsSaveCustomProvider(draft.body, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return CustomProvider.list(answer)
    }

    func testCustomProvider(_ draft: CustomProviderDraft) async throws -> CustomProviderTest {
        CustomProviderTest(try await client.settingsValidateCustomProvider(draft.body))
    }

    /// Makes it the gateway's default model (its own default model).
    func activateCustomProvider(_ id: String) async throws {
        let answer = try await client.settingsActivateCustomProvider(id, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
    }

    func deleteCustomProvider(_ id: String) async throws -> [CustomProvider] {
        let answer = try await client.settingsDeleteCustomProvider(id, query: profileQuery)
        if answer["ok"]?.bool == false { throw SettingsSaveError.refused }
        return CustomProvider.list(answer)
    }

    // MARK: Config validation issues (v1.0.0)

    /// [v1.0.0] `GET /api/config/issues?profile=...`: startup `config.yaml` warnings/errors.
    /// Returns `[]` cleanly on pre-v1.0.0 gateways (HTTP 404).
    func configIssues() async throws -> [ConfigIssue] {
        do {
            return ConfigIssue.list(try await client.settingsConfigIssues(query: profileQuery))
        } catch let error as HTTPError where error.status == 404 {
            return []
        }
    }

    // MARK: RPC (vault, billing)

    func rpc(_ method: String, _ params: JSONValue = .object([:])) async throws -> JSONValue {
        try await client.settingsRPC(method, params)
    }

    /// [v1.0.0] Edits a local vault item in place (`vault.update`). Fields left out (including `password` inside
    /// `secret`) preserve their stored values on the gateway.
    @discardableResult
    func updateVaultItem(id: String?, label: String? = nil, origin: String? = nil, secret: [String: JSONValue]? = nil) async throws -> String {
        var params: [String: JSONValue] = [:]
        if let profile, !profile.isEmpty { params["profile"] = .string(profile) }
        if let id, !id.isEmpty { params["id"] = .string(id) }
        if let label { params["label"] = .string(label) }
        if let origin { params["origin"] = .string(origin) }
        if let secret { params["secret"] = .object(secret) }
        let answer = try await rpc(SettingsAuthMethod.vaultUpdate, .object(params))
        return RosterText.trimmed(answer["id"]) ?? id ?? ""
    }
}

// MARK: - Answers

nonisolated enum SettingsSaveError: Error, LocalizedError, Equatable {
    case refused
    case message(String)
    var errorDescription: String? {
        switch self {
        case .refused: String(localized: "Your gateway didn’t accept the change.")
        case .message(let text): text
        }
    }
}

nonisolated enum ModelSetError: Error, LocalizedError, Equatable {
    case confirm(String)
    var errorDescription: String? {
        if case .confirm(let message) = self { return message }
        return nil
    }
}

/// A provider row of `/api/model/options` (`ModelOptionProvider`).
nonisolated struct ModelProviderOption: Sendable, Hashable, Identifiable {
    var slug: String
    var name: String
    var models: [String]
    var capabilities: [String: ModelCapabilities] = [:]
    var authenticated: Bool?
    var authType: String?
    var keyEnv: String?
    var apiURL: String?
    var isCurrent: Bool
    var usage: ProviderUsage? = nil
    var limit: ProviderLimit? = nil
    var id: String { slug }

    init(slug: String, name: String, models: [String], capabilities: [String: ModelCapabilities] = [:],
         authenticated: Bool? = nil, authType: String? = nil, keyEnv: String? = nil,
         apiURL: String? = nil, isCurrent: Bool = false, usage: ProviderUsage? = nil, limit: ProviderLimit? = nil) {
        self.slug = slug; self.name = name; self.models = models; self.capabilities = capabilities
        self.authenticated = authenticated; self.authType = authType
        self.keyEnv = keyEnv; self.apiURL = apiURL; self.isCurrent = isCurrent; self.usage = usage; self.limit = limit
    }

    init?(_ value: JSONValue) {
        guard let slug = value["slug"]?.string else { return nil }
        var caps: [String: ModelCapabilities] = [:]
        for (id, entry) in value["capabilities"]?.object ?? [:] {
            caps[id] = ModelCapabilities(fast: entry["fast"]?.bool, reasoning: entry["reasoning"]?.bool,
                                         canDisableReasoning: entry["can_disable_reasoning"]?.bool,
                                         daybreak: entry["daybreak"]?.bool,
                                         ultrafast: entry["ultrafast"]?.bool,
                                         contextWindow: entry["context_window"]?.int.flatMap { $0 > 0 ? $0 : nil },
                                         reasoningEfforts: entry["reasoning_efforts"]?.array?.compactMap(\.string))
        }
        self.init(slug: slug, name: RosterText.trimmed(value["name"]) ?? slug, models: value["models"]?.array?.compactMap(\.string) ?? [],
                  capabilities: caps,
                  authenticated: value["authenticated"]?.bool, authType: value["auth_type"]?.string,
                  keyEnv: RosterText.trimmed(value["key_env"]), apiURL: RosterText.trimmed(value["api_url"]),
                  isCurrent: value["is_current"]?.bool ?? false,
                  usage: ProviderUsage(json: value["usage"]),
                  limit: ProviderLimit(json: value["limit"]))
    }

    /// Signed in or has models (`isProviderReady`).
    var isReady: Bool { authenticated != false || !models.isEmpty }
}

/// One auxiliary task's model (`AuxiliaryTaskAssignment`).
nonisolated struct AuxiliaryAssignment: Sendable, Hashable, Identifiable {
    var task: String
    var provider: String
    var model: String
    var baseURL: String
    var id: String { task }

    init(task: String, provider: String, model: String, baseURL: String = "") {
        self.task = task; self.provider = provider; self.model = model; self.baseURL = baseURL
    }

    init?(_ value: JSONValue) {
        guard let task = value["task"]?.string else { return nil }
        self.init(task: task, provider: value["provider"]?.string ?? "", model: value["model"]?.string ?? "",
                  baseURL: value["base_url"]?.string ?? "")
    }

    /// "auto" / "main" / empty: it follows the main model.
    var followsMain: Bool { ["", "auto", "main"].contains(provider.lowercased()) }

    static let titles: [String: String] = [
        "vision": String(localized: "Vision"), "compression": String(localized: "Compression"), "skills_hub": String(localized: "Skills Hub"), "approval": String(localized: "Approvals"), "mcp": String(localized: "Connectors"),   /* Stress test 2026-10-28 #59, round 2 (both) */
        "title_generation": String(localized: "Chat Titles"), "review": String(localized: "Review"), "triage_specifier": String(localized: "Triage"), "kanban_decomposer": String(localized: "Kanban Planning"),
        "profile_describer": String(localized: "Bot Descriptions"), "curator": String(localized: "Curator"),
    ]

    static func title(_ task: String) -> String { titles[task] ?? ConfigText.pretty(task) }
}

/// Validates external OAuth URLs (`auth_url`, `connections_url`, `docs_url`, `account_card.links`).
/// Requires `https://`, a non-empty host, and no embedded userinfo (`user == nil && password == nil`).
nonisolated enum OAuthURLPolicy {
    static func validatedURL(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              let parts = URLComponents(string: trimmed),
              let url = parts.url,
              parts.user == nil, parts.password == nil,
              url.user == nil, url.password == nil,
              parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        return url
    }

    static func validatedString(_ raw: String?) -> String? {
        validatedURL(raw)?.absoluteString
    }
}

/// [v0.23.6] External link declared by a provider profile's `account_card.links`.
nonisolated struct OAuthAccountLink: Sendable, Hashable, Identifiable {
    var label: String
    var url: String
    var id: String { "\(label)|\(url)" }

    init(label: String, url: String) {
        self.label = label; self.url = url
    }

    init?(_ value: JSONValue) {
        guard let label = RosterText.trimmed(value["label"]),
              let url = OAuthURLPolicy.validatedString(RosterText.trimmed(value["url"])) else { return nil }
        self.label = label
        self.url = url
    }
}

/// [v0.23.6] Response from `POST /api/providers/oauth/{id}/start`.
nonisolated struct OAuthStartSession: Sendable, Hashable {
    var sessionId: String
    var flow: String
    var authURL: String?
    var userCode: String?
    var expiresIn: Int?

    init?(_ value: JSONValue) {
        guard let sessionId = RosterText.trimmed(value["session_id"]) else { return nil }
        self.sessionId = sessionId
        self.flow = RosterText.trimmed(value["flow"]) ?? "pkce"
        let rawAuthURL = RosterText.trimmed(value["auth_url"])
            ?? RosterText.trimmed(value["verification_uri_complete"])
            ?? RosterText.trimmed(value["verification_uri"])
        if let rawAuthURL {
            guard let safe = OAuthURLPolicy.validatedString(rawAuthURL) else { return nil }
            self.authURL = safe
        } else {
            self.authURL = nil
        }
        self.userCode = RosterText.trimmed(value["user_code"])
        self.expiresIn = value["expires_in"]?.int
    }
}

/// [v0.23.6] Response from `GET /api/providers/oauth/{id}/poll/{session_id}` or `POST .../submit`.
nonisolated struct OAuthPollResult: Sendable, Hashable {
    var status: String
    var error: String?
    var message: String?

    var isApproved: Bool { status == "approved" || status == "ok" }
    var isPending: Bool { status == "pending" }

    init(_ value: JSONValue) {
        if let s = RosterText.trimmed(value["status"])?.lowercased() {
            status = s
        } else if value["ok"]?.bool == true {
            status = "approved"
        } else {
            status = "error"
        }
        error = RosterText.trimmed(value["error"])
        message = RosterText.trimmed(value["message"]) ?? RosterText.trimmed(value["detail"])
    }
}

/// [v0.23.6] Response from `DELETE /api/providers/oauth/{id}` (supports `mode=sign_out|disconnect`, `sub=...`).
nonisolated struct OAuthDisconnectResult: Sendable, Hashable {
    var provider: String
    var mode: String
    var revoked: Bool
    var revokeError: String?
    var connectionsURL: String?
    var removedSubs: [String]

    init(_ value: JSONValue, fallbackProvider: String, fallbackMode: String) {
        provider = RosterText.trimmed(value["provider"]) ?? fallbackProvider
        mode = RosterText.trimmed(value["mode"]) ?? fallbackMode
        revoked = value["revoked"]?.bool ?? false
        revokeError = RosterText.trimmed(value["revoke_error"])
        connectionsURL = OAuthURLPolicy.validatedString(RosterText.trimmed(value["connections_url"]))
        removedSubs = (value["removed_subs"]?.array ?? []).compactMap(\.string)
    }
}

/// A provider sign-in row of `/api/providers/oauth` (Hermes v0.23.6: PKCE, inherited status, disconnect hints,
/// saved_model completion, and provider-driven account_card extras).
nonisolated struct OAuthProviderRow: Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var connected: Bool
    var detail: String?
    /// [provider-add] Hermes can sign it out itself (`disconnectable`; false for a sign-in another app owns, like Claude
    /// Code's, or one that is really an API key). An older Hermes without the field offers no Sign Out.
    var canSignOut: Bool
    /// [v0.23.6] `"pkce"`, `"device_code"`, `"external"`, etc.
    var flow: String = "external"
    var cliCommand: String? = nil
    var docsURL: String? = nil
    var disconnectHint: String? = nil
    var disconnectCommand: String? = nil
    /// [v0.23.6] True when a named profile inherits this login from the default profile (`status.inherited`).
    var inherited: Bool = false
    /// [v0.23.6] `"saved_model"` when OAuth sign-in is discontinued (e.g. Qwen) and the saved model remains usable via key.
    var completion: String? = nil
    /// [v0.23.6] Provider-driven account_card presentation extras (`oauth_pkce.py`).
    var splitSignOut: Bool = false
    var subtitle: String? = nil
    var planNotice: String? = nil
    var connectionsLabel: String? = nil
    var connectionsURL: String? = nil
    var links: [OAuthAccountLink] = []
    var signInLabel: String? = nil
    var signOutLabel: String? = nil
    var signOutConfirm: String? = nil
    var disconnectLabel: String? = nil
    var disconnectConfirm: String? = nil

    var isPKCE: Bool { flow.lowercased() == "pkce" }
    var isSavedModelCompletion: Bool { completion?.lowercased() == "saved_model" }
    var effectiveSignInLabel: String { signInLabel ?? String(localized: "Sign In") }
    var effectiveSignOutLabel: String { signOutLabel ?? String(localized: "Sign Out") }
    var effectiveDisconnectLabel: String { disconnectLabel ?? String(localized: "Disconnect") }

    init(id: String, name: String, connected: Bool, detail: String? = nil, canSignOut: Bool = false,
         flow: String = "external", cliCommand: String? = nil, docsURL: String? = nil,
         disconnectHint: String? = nil, disconnectCommand: String? = nil, inherited: Bool = false,
         completion: String? = nil, splitSignOut: Bool = false, subtitle: String? = nil,
         planNotice: String? = nil, connectionsLabel: String? = nil, connectionsURL: String? = nil,
         links: [OAuthAccountLink] = [], signInLabel: String? = nil, signOutLabel: String? = nil,
         signOutConfirm: String? = nil, disconnectLabel: String? = nil, disconnectConfirm: String? = nil) {
        self.id = id; self.name = name; self.connected = connected; self.detail = detail; self.canSignOut = canSignOut
        self.flow = flow; self.cliCommand = cliCommand; self.docsURL = docsURL
        self.disconnectHint = disconnectHint; self.disconnectCommand = disconnectCommand; self.inherited = inherited
        self.completion = completion; self.splitSignOut = splitSignOut; self.subtitle = subtitle
        self.planNotice = planNotice; self.connectionsLabel = connectionsLabel; self.connectionsURL = connectionsURL
        self.links = links; self.signInLabel = signInLabel; self.signOutLabel = signOutLabel
        self.signOutConfirm = signOutConfirm; self.disconnectLabel = disconnectLabel; self.disconnectConfirm = disconnectConfirm
    }

    init?(_ value: JSONValue) {
        guard let id = value["id"]?.string ?? value["provider"]?.string else { return nil }
        self.id = id
        name = RosterText.trimmed(value["name"]) ?? RosterText.trimmed(value["label"]) ?? ConfigText.pretty(id)
        let status = value["status"]
        connected = value["logged_in"]?.bool ?? value["connected"]?.bool ?? status?["logged_in"]?.bool ?? false
        detail = RosterText.trimmed(value["account"]) ?? RosterText.trimmed(status?["account_tier"]) ?? RosterText.trimmed(value["description"])
        canSignOut = connected && value["disconnectable"]?.bool == true
        flow = RosterText.trimmed(value["flow"]) ?? "external"
        cliCommand = RosterText.trimmed(value["cli_command"])
        docsURL = OAuthURLPolicy.validatedString(RosterText.trimmed(value["docs_url"]))
        disconnectHint = RosterText.trimmed(value["disconnect_hint"])
        disconnectCommand = RosterText.trimmed(value["disconnect_command"])
        inherited = status?["inherited"]?.bool ?? value["inherited"]?.bool ?? false
        completion = RosterText.trimmed(value["completion"])
        splitSignOut = value["split_sign_out"]?.bool == true
        subtitle = RosterText.trimmed(value["subtitle"])
        planNotice = RosterText.trimmed(value["plan_notice"])
        connectionsLabel = RosterText.trimmed(value["connections_label"])
        connectionsURL = OAuthURLPolicy.validatedString(RosterText.trimmed(value["connections_url"]))
        links = (value["links"]?.array ?? []).compactMap(OAuthAccountLink.init)
        signInLabel = RosterText.trimmed(value["sign_in_label"])
        signOutLabel = RosterText.trimmed(value["sign_out_label"])
        signOutConfirm = RosterText.trimmed(value["sign_out_confirm"])
        disconnectLabel = RosterText.trimmed(value["disconnect_label"])
        disconnectConfirm = RosterText.trimmed(value["disconnect_confirm"])
    }
}

// MARK: - Failure words (`loadErrorText` / `saveFailureText`)

nonisolated enum SettingsErrorText {
    private static func raw(_ error: Error) -> String {
        if let http = error as? HTTPError {
            if let body = http.body, let data = body.data(using: .utf8), let json = try? JSONValue.parse(data),
               let detail = json["detail"]?.string ?? json["error"]?.string ?? json["message"]?.string {
                return detail
            }
            return String(localized: "HTTP \(http.status)")
        }
        if let rpc = error as? RPCError { return rpc.message }
        return (error as? LocalizedError)?.errorDescription ?? ""
    }

    private static func network(_ text: String) -> Bool {
        text.range(of: #"not connected|not open|offline|can.t reach|could not connect|network connection|internet connection|-100[3459]\b|socket"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func timeout(_ text: String) -> Bool {
        text.range(of: #"timed?\s*out|timeout|took too long|-1001\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Server diagnostics can be short, well-formed strings too. Only pass through known user-facing reasons.
    private static func reason(_ error: Error, text: String) -> String? {
        if let rpc = error as? RPCError {
            if rpc.isConnectionLost { return rpc.plainReason }
            if let failure = rpc.notSentBecause { return failure.message }
            if rpc.code == -32601 || rpc.code == -32602 || rpc.code == -32600 { return rpc.plainReason }
        }
        if text == BotWriteError.readOnlyReason { return text }
        switch text.lowercased() {
        case "disk full", "no space left on device": return String(localized: "disk full")
        case "managed install": return String(localized: "Managed install")
        default: break
        }
        if let http = error as? HTTPError {
            switch http.status {
            case 401, 403, 429: return GatewayFailure.from(http).message
            case 400, 404, 408, 409, 413, 422, 502, 503, 504: return http.plainWords
            default: break
            }
        }
        return nil
    }

    static func detail(_ error: Error) -> String? {
        if let http = error as? HTTPError { return String(localized: "HTTP \(http.status)") }
        if let rpc = error as? RPCError { return "RPC \(rpc.code)" }
        return nil
    }

    /// Why a Settings list didn't load, in words (never the transport string).
    static func load(_ error: Error) -> String {
        if let failure = error as? GatewayFailure { return failure.localizedDescription }
        if (error as? HTTPError)?.status == 404 { return MoreWire.olderHermes }
        let text = raw(error)
        if let reason = reason(error, text: text) { return reason }
        if timeout(text) { return String(localized: "Your gateway didn’t answer in time. It may be busy; try again in a moment.") }
        if network(text) || (error as? RPCError)?.isNotConnected == true { return String(localized: "InkBot can’t reach your gateway right now. It tries again when the connection is back.") }
        return String(localized: "Your gateway couldn’t send this list. Try again in a moment.")
    }

    /// Why a save didn't reach the gateway, in words.
    static func save(_ error: Error) -> String {
        if let failure = error as? GatewayFailure { return failure.localizedDescription }
        let text = raw(error)
        if let reason = reason(error, text: text) { return reason }
        if timeout(text) { return String(localized: "Your gateway didn’t answer in time. Try again in a moment.") }
        if network(text) || (error as? RPCError)?.isNotConnected == true { return String(localized: "InkBot can’t reach your gateway right now. Try again when it’s back.") }
        return String(localized: "Your gateway didn’t accept the change.")
    }
}
