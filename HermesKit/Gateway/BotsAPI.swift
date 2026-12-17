// [gateway-api] Bots domain: profiles (roster reads, create, configure), profile assets (heads/pictures), the Bot Chat
// registry lookup (`session.list` / `session.title`) and the new-bot runtime check — the calls `BotStore` and
// `BotStore+Editing` make. Wire names live in `BotsMethod` (kept here, not in the shared `HermesMethods.swift`);
// callers pass their own timing knobs as `timeout` so behavior stays with the store.

import Foundation

nonisolated enum BotsMethod {
    static let profilesList = "profiles.list"
    static let profilesCreate = "profiles.create"
    static let profilesConfigure = "profiles.configure"
    static let profilesSetAsset = "profiles.set_asset"
    static let profilesGetAsset = "profiles.get_asset"
    static let sessionList = "session.list"
    static let sessionTitle = "session.title"
    static let setupRuntimeCheck = "setup.runtime_check"
}

extension GatewayClient {
    // MARK: Profiles (RPC)

    /// `profiles.list` — `{include_sessions: false}` for the slim rows, no params for the full roster.
    func botsProfilesList(includeSessions: Bool? = nil, timeout: Duration) async throws -> JSONValue {
        var params: [String: JSONValue] = [:]
        if let includeSessions { params["include_sessions"] = .bool(includeSessions) }
        return try await call(BotsMethod.profilesList, .object(params), timeout: timeout)
    }

    /// `profiles.create {name, description, clone_from: "default", no_skills: false, share_auth: true, soul}` — New Bot.
    func botsProfilesCreate(name: String, description: String, soul: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.profilesCreate,
                       ["name": .string(name), "description": .string(description), "clone_from": "default",
                        "no_skills": false, "share_auth": true, "soul": .string(soul)],
                       timeout: timeout)
    }

    /// `profiles.configure {name, ui_meta, [ui_meta_expected_revisions]}` — the whole merged `ui_meta` write.
    func botsProfilesConfigure(name: String, uiMeta: [String: JSONValue], expectedRevisions: [String: JSONValue]? = nil,
                               timeout: Duration) async throws -> JSONValue {
        var params: [String: JSONValue] = ["name": .string(name), "ui_meta": .object(uiMeta)]
        if let expectedRevisions { params["ui_meta_expected_revisions"] = .object(expectedRevisions) }
        return try await call(BotsMethod.profilesConfigure, .object(params), timeout: timeout)
    }

    /// `profiles.configure` with a caller-built body (Edit Bot sends `name`, `ui_meta` and/or `description`).
    func botsProfilesConfigure(_ params: [String: JSONValue], timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.profilesConfigure, .object(params), timeout: timeout)
    }

    // MARK: Profile assets (RPC)

    /// `profiles.set_asset {name, asset, data}` — store an asset (a saved head's PNG as the avatar).
    func botsProfilesSetAsset(name: String, asset: String, data: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.profilesSetAsset,
                       ["name": .string(name), "asset": .string(asset), "data": .string(data)],
                       timeout: timeout)
    }

    /// `profiles.set_asset {name, asset, clear: true}` — remove the asset.
    func botsProfilesClearAsset(name: String, asset: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.profilesSetAsset,
                       ["name": .string(name), "asset": .string(asset), "clear": true],
                       timeout: timeout)
    }

    /// `profiles.get_asset {name, asset}` — the stored asset's `{found, data}`.
    func botsProfilesGetAsset(name: String, asset: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.profilesGetAsset,
                       ["name": .string(name), "asset": .string(asset)],
                       timeout: timeout)
    }

    // MARK: Bot Chat registry (RPC)

    /// `session.list {profile, title, limit, include_hidden: true}` — the Bot Chat registry lookup.
    func botsSessionList(profile: String, title: String, limit: Int, includeHidden: Bool, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.sessionList,
                       ["profile": .string(profile), "title": .string(title), "limit": .number(Double(limit)),
                        "include_hidden": .bool(includeHidden)],
                       timeout: timeout)
    }

    /// `session.title {session_id, title, profile}` — materialise a minted Bot Chat row.
    func botsSessionTitle(sessionId: String, title: String, profile: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.sessionTitle,
                       ["session_id": .string(sessionId), "title": .string(title), "profile": .string(profile)],
                       timeout: timeout)
    }

    /// `setup.runtime_check {profile}` — whether a new bot still needs a model (`ok: false`).
    func botsRuntimeCheck(profile: String, timeout: Duration) async throws -> JSONValue {
        try await call(BotsMethod.setupRuntimeCheck, ["profile": .string(profile)], timeout: timeout)
    }
}
