// [gateway-api] App and Pages/Plugins domain: the wire names, REST paths and typed `GatewayClient` calls behind the
// browser preview vault, plugin deployment pages, Nous sign-in, usage/billing, foreign sessions, cron jobs/blueprints,
// artifacts, workspace file reads, profiles, star map, dashboard plugin pages and proactive push routes. Feature code
// calls these helpers; the wire names and paths live in `AppPagesMethod` / `AppPagesPath` in this file.

import Foundation

/// RPC names owned by the App / Pages / Plugins domain.
nonisolated enum AppPagesMethod {
    // Browser preview vault
    static let vaultList = "vault.list"
    static let vaultSources = "vault.sources"
    static let vaultPreviewFill = "vault.preview.fill"
    static let vaultUnlock = "vault.unlock"

    // Billing & processes
    static let billingState = "billing.state"
    static let processList = "process.list"

    // Foreign sessions
    static let sessionForeignList = "session.foreign.list"
    static let sessionForeignPreview = "session.foreign.preview"
    static let sessionForeignImport = "session.foreign.import"

    // Session operations
    static let sessionCompress = "session.compress"
    static let sessionReset = "session.reset"
    static let sessionActivate = "session.activate"

    // Cron inbox
    static let inboxList = "inbox.list"
    static let inboxRead = "inbox.read"
}

/// REST paths owned by the App / Pages / Plugins domain.
nonisolated enum AppPagesPath {
    // Status & maintenance
    static let status = "/api/status"
    static let gatewayRestart = "/api/gateway/restart"
    static let opsDoctor = "/api/ops/doctor"

    // Hermes update
    static let hermesUpdate = "/api/hermes/update"
    static let hermesUpdateCheck = "/api/hermes/update/check"
    static let hermesUpdateChannel = "/api/hermes/update/channel"
    static let hermesUpdateActiveWork = "/api/hermes/update/active-work"
    static let hermesUpdateCancel = "/api/hermes/update/cancel"
    static let hermesUpdateReceipt = "/api/hermes/update/receipt"
    static func actionStatus(_ name: String) -> String {
        "/api/actions/" + PagesREST.segment(name) + "/status"
    }

    // Filesystem & workspace
    static let fsList = "/api/fs/list"
    static let fsStat = "/api/fs/stat"
    static let fsDownload = "/api/fs/download"
    static let fsDefaultCwd = "/api/fs/default-cwd"
    static let fsGitRoot = "/api/fs/git-root"
    static let fsReadDataUrl = "/api/fs/read-data-url"
    static let systemStats = "/api/system/stats"

    // Profiles & sessions
    static let profiles = "/api/profiles"
    static let profilesSessions = "/api/profiles/sessions"
    static let profilesSessionsSidebar = "/api/profiles/sessions/sidebar"
    static let modelOptions = "/api/model/options"
    static let sessionsPrefix = "/api/sessions/"
    static func profile(_ name: String) -> String {
        "/api/profiles/" + PagesREST.segment(name)
    }
    static func sessionMessages(_ id: String) -> String {
        "/api/sessions/" + PagesREST.segment(id) + "/messages"
    }

    // OAuth providers (Nous sign-in)
    static let providersOAuth = "/api/providers/oauth"
    static let oauthNousStart = "/api/providers/oauth/nous/start"
    static func oauthNousPoll(_ encodedSession: String) -> String {
        "/api/providers/oauth/nous/poll/" + encodedSession
    }
    static func oauthSession(_ session: String) -> String {
        "/api/providers/oauth/sessions/" + session
    }

    // Cron jobs, blueprints & delivery
    static let cronJobs = "/api/cron/jobs"
    static let cronBlueprints = "/api/cron/blueprints"
    static let cronBlueprintsInstantiate = "/api/cron/blueprints/instantiate"
    static let cronDeliveryTargets = "/api/cron/delivery-targets"
    static func cronJob(_ id: String) -> String {
        "/api/cron/jobs/" + PagesREST.segment(id)
    }

    // Learning / star map
    static let learningGraph = "/api/learning/graph"
    static let learningNode = "/api/learning/node"

    // Messaging / webhooks / pages
    static let messagingPlatforms = "/api/messaging/platforms"
    static let webhooks = "/api/webhooks"

    // Plugin routes
    static let inkbotBridge = "/api/plugins/inkbot-bridge"
    static let inkbotBridgeLogs = "/api/plugins/inkbot-bridge/logs"
    static let inkbotBridgeCronWorking = "/api/plugins/inkbot-bridge/cron/working"
    static let deployment = "/api/plugins/inkbot-bridge/deployment"
    static let deploymentPrompt = "/api/plugins/inkbot-bridge/deployment/prompt"
    static let inkbotBrowser = "/api/plugins/inkbot-browser"
    static let inkbotProactive = "/api/plugins/inkbot-proactive"
    static let inkbotProactiveCards = "/api/plugins/inkbot-proactive/cards"
    static let inkbotProactiveTaskStates = "/api/plugins/inkbot-proactive/tasks/states"
    static let kanban = "/api/plugins/kanban"
    static let dashboardPlugins = "/api/dashboard/plugins"
    static let dashboardPluginsRescan = "/api/dashboard/plugins/rescan"
    static func plugin(_ id: String) -> String {
        "/api/plugins/\\(id)"
    }
    static func pluginEndpoint(_ id: String, _ endpoint: String) -> String {
        "/api/plugins/\\(id)/\\(endpoint)"
    }
    static func pluginMessageContent(route: String, encodedSession: String, row: Int) -> String {
        "/api/plugins/\\(route)/sessions/\\(encodedSession)/messages/\\(row)/content"
    }
}

extension GatewayClient {
    // MARK: Browser preview vault (RPC)

    /// `vault.list` — the vault's saved logins for the browser's preview fill.
    func vaultList(_ params: JSONValue, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(AppPagesMethod.vaultList, params, timeout: timeout)
    }

    /// `vault.sources` — the vault sources and whether each is locked.
    func vaultSources(_ params: JSONValue, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(AppPagesMethod.vaultSources, params, timeout: timeout)
    }

    /// `vault.preview.fill` — fills one login into the browser preview target.
    func vaultPreviewFill(_ params: JSONValue, timeout: Duration = .seconds(35)) async throws -> JSONValue {
        try await call(AppPagesMethod.vaultPreviewFill, params, timeout: timeout)
    }

    /// `vault.unlock` — unlocks one vault source.
    func vaultUnlock(_ params: JSONValue, timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(AppPagesMethod.vaultUnlock, params, timeout: timeout)
    }

    // MARK: Billing & processes (RPC)

    /// `billing.state` — Nous's balance with its states.
    func billingState(_ params: JSONValue, timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(AppPagesMethod.billingState, params, timeout: timeout)
    }

    /// `process.list` — the gateway's background processes for a session.
    func processList(_ params: JSONValue, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(AppPagesMethod.processList, params, timeout: timeout)
    }

    // MARK: Foreign sessions (RPC)

    /// `session.foreign.list` — conversations available to import.
    func foreignSessionsList(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionForeignList, params, timeout: timeout)
    }

    /// `session.foreign.preview` — one foreign conversation's preview.
    func foreignSessionsPreview(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionForeignPreview, params, timeout: timeout)
    }

    /// `session.foreign.import` — brings one foreign conversation into Hermes.
    func foreignSessionsImport(_ params: JSONValue, timeout: Duration = .seconds(60)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionForeignImport, params, timeout: timeout)
    }

    // MARK: Session operations (RPC)

    /// `session.compress` — compacts a session's context.
    func compressSession(_ params: JSONValue, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionCompress, params, timeout: timeout)
    }

    /// `session.reset` — clears a session's conversation context.
    func resetSession(_ params: JSONValue, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionReset, params, timeout: timeout)
    }

    /// `session.activate` — reattaches an off-screen turn to this socket.
    func activateSession(_ params: JSONValue, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(AppPagesMethod.sessionActivate, params, timeout: timeout)
    }

    // MARK: Cron inbox (RPC)

    /// `inbox.list` — scheduled job runs filed by `deliver=inbox`.
    func inboxList(_ params: JSONValue, timeout: Duration = .seconds(10)) async throws -> JSONValue {
        try await call(AppPagesMethod.inboxList, params, timeout: timeout)
    }

    /// `inbox.read` — marks one inbox run read or unread.
    func inboxRead(_ params: JSONValue, timeout: Duration = .seconds(10)) async throws -> JSONValue {
        try await call(AppPagesMethod.inboxRead, params, timeout: timeout)
    }
}
