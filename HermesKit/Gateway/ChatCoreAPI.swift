// [gateway-api] Chat core domain: the live chat's stored-session RPCs (activate/close/branch/steer/title/worktrees/
// prune), the prompts and queue controls (`prompt.*`), the attachment RPCs (`image.*`, `file.attach`), the bot-profile
// writes `BotStore` makes with caller-built bodies, the InkBot add-on routes (`/api/plugins/inkbot-bridge/…`) and the
// remaining REST reads/writes the chat stores share (files, ui-preferences, model options, link previews, profile
// export). Wire names and paths stay in `ChatCoreMethod` / `ChatCorePath` here; feature code calls these typed helpers.
// Calls already covered by another domain file (`ChatScreenAPI`, `SessionsAPI`, `ActivityAPI`, `BotsAPI`,
// `CapabilitiesAPI`) are reused there instead of duplicated here.

import Foundation

/// RPC names for the chat core domain.
nonisolated enum ChatCoreMethod {
    // Stored/live session lifecycle (RPC)
    static let sessionResume = "session.resume"
    static let sessionInterrupt = "session.interrupt"
    static let sessionDelete = "session.delete"
    static let sessionArchive = "session.archive"
    static let sessionSetHidden = "session.set_hidden"
    static let sessionClose = "session.close"
    static let sessionCreate = "session.create"
    static let sessionActivate = "session.activate"
    static let sessionBranchStored = "session.branch_stored"
    static let sessionBranch = "session.branch"
    static let sessionSteer = "session.steer"
    static let sessionTitle = "session.title"
    static let sessionWorktrees = "session.worktrees"
    static let sessionPrune = "session.prune"

    // Session-scoped slash/command methods sent through the chat's generic `sessionCall`
    static let slashExec = "slash.exec"
    static let commandDispatch = "command.dispatch"
    static let sessionExport = "session.export"
    static let sessionSave = "session.save"
    static let sessionCompress = "session.compress"
    static let processStop = "process.stop"

    // Prompts and queue controls (RPC)
    static let promptCancel = "prompt.cancel"
    static let composerPreflight = "plugin.inkbot-bridge.composer.preflight"
    static let subscriptionCurrent = "plugin.inkbot-bridge.subscriptions.current"
    static let subscriptionSelect = "plugin.inkbot-bridge.subscriptions.select"
    static let subscriptionGrokUsage = "plugin.inkbot-bridge.subscriptions.grok_usage"
    static let promptSteerQueued = "prompt.steer_queued"
    static let promptResumeQueue = "prompt.resume_queue"

    // Config (RPC)
    static let configGet = "config.get"
    static let configSet = "config.set"

    // Models (RPC)
    static let modelOptions = "model.options"

    // Attachments (RPC)
    static let imageAttach = "image.attach"
    static let imageAttachBytes = "image.attach_bytes"
    static let imageDetach = "image.detach"
    static let fileAttach = "file.attach"

    // Bot profiles (RPC)
    static let profilesCreate = "profiles.create"
    static let profilesSetAsset = "profiles.set_asset"

    // Bot deliveries (RPC)
    static let botDeliveryList = "bot_delivery.list"
}

/// REST paths for the chat core domain.
nonisolated enum ChatCorePath {
    /// Managed files on the gateway (upload root, stream upload, staging folders, folders).
    static let files = "/api/files"
    static let filesUploadStream = "/api/files/upload-stream"
    static let filesMkdir = "/api/files/mkdir"

    /// InkBot add-on routes.
    static let serveWorking = "/api/plugins/inkbot-bridge/serve/working"
    static let sessionsWorking = "/api/plugins/inkbot-bridge/sessions/working"
    static let prRepos = "/api/plugins/inkbot-bridge/sessions/pr-repos"
    static let prMark = "/api/plugins/inkbot-bridge/sessions/pr-mark"
    static let prStatus = "/api/plugins/inkbot-bridge/sessions/pr-status"

    /// Chat lists.
    static let profileSessions = "/api/profiles/sessions"
    static let profileSessionsSidebar = "/api/profiles/sessions/sidebar"

    /// UI preferences.
    static let uiPreferences = "/api/ui-preferences"

    /// Link previews.
    static let gitHubPR = "/api/git/github-pr"
    static let linearIssue = "/api/linear/issue"

    /// Model options list.
    static let modelOptions = "/api/model/options"

    /// One stored session (`/api/sessions/{id}`).
    static func session(_ id: String) -> String { "/api/sessions/" + HistoryRequest.encodePathSegment(id) }
    /// A stored session's messages (`/api/sessions/{id}/messages`).
    static func sessionMessages(_ id: String) -> String { session(id) + "/messages" }
    /// One stored message (`/api/sessions/{id}/messages/{message_id}`).
    static func sessionMessage(_ id: String, _ messageId: Int) -> String { sessionMessages(id) + "/" + String(messageId) }
    /// The performance plugin's rewrite of a session's messages (`/api/plugins/{route}/sessions/{id}/messages`).
    static func pluginSessionMessages(routeName: String, session id: String) -> String {
        "/api/plugins/" + routeName + "/sessions/" + HistoryRequest.encodePathSegment(id) + "/messages"
    }
    /// One bot profile (`/api/profiles/{name}`), keeping slashes encoded.
    static func profile(_ name: String) -> String {
        "/api/profiles/" + (name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? name)
    }
    /// A profile's portable export archive download.
    static func profileExportDownload(_ profileName: String) -> String {
        "/api/profiles/" + HistoryRequest.encodePathSegment(profileName) + "/export/download"
    }
}

/// Never use a reply from another provider, including after a concurrent model change.
nonisolated struct SubscriptionRoute: Sendable, Equatable {
    var selected: String?
    var choices = Set<String>()
    var pending = false
    var accepted = false

    init(_ result: JSONValue, expected provider: String) {
        guard !provider.isEmpty, result["provider"]?.string == provider, result["status"]?.string == "ok" else { return }
        accepted = true
        if let id = result["account_id"]?.string, !id.isEmpty { selected = id }
        choices = Set((result["switchable_ids"]?.array ?? []).compactMap(\.string).filter { !$0.isEmpty })
        pending = result["pending"]?.bool == true
    }
}

extension GatewayClient {
    nonisolated func grokUsage(profile: String, refresh: Bool) async throws -> JSONValue {
        var params: [String: JSONValue] = ["profile": .string(profile.isEmpty ? "default" : profile)]
        if refresh { params["refresh"] = true }
        return try await call(ChatCoreMethod.subscriptionGrokUsage, .object(params), timeout: .seconds(5))
    }

    func subscriptionRoute(session: String, profile: String?, provider: String, selecting id: String? = nil) async throws -> SubscriptionRoute {
        var params: [String: JSONValue] = ["session_id": .string(session), "provider": .string(provider)]
        if let profile, !profile.isEmpty { params["profile"] = .string(profile) }
        if let id { params["account_id"] = .string(id) }
        let result = try await call(id == nil ? ChatCoreMethod.subscriptionCurrent : ChatCoreMethod.subscriptionSelect,
                                    .object(params), timeout: .seconds(6))
        return SubscriptionRoute(result, expected: provider)
    }

    // MARK: - Session lifecycle (RPC)

    /// `session.close` — closes the chat's live runtime.
    func chatCloseSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionClose, params, timeout: timeout)
    }

    /// `session.branch_stored` — branches a stored chat into a new one.
    func chatBranchStoredSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionBranchStored, params, timeout: timeout)
    }

    /// `session.create` — creates a stored chat from a caller-built body (e.g. a branch fallback).
    func chatCreateSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionCreate, params, timeout: timeout)
    }

    /// `session.activate` — the chat's live snapshot for an existing runtime id.
    func chatActivateSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionActivate, params, timeout: timeout)
    }

    /// `session.steer` — redirects the running turn with a message.
    func chatSteerSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionSteer, params, timeout: timeout)
    }

    /// `session.title` — renames a chat through its live runtime id.
    func chatTitleSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionTitle, params, timeout: timeout)
    }

    /// `session.worktrees` — a chat's git worktrees (`{worktrees: [...]}`).
    func chatWorktrees(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionWorktrees, params, timeout: timeout)
    }

    /// `session.prune` — removes stored chats by id/filter.
    func chatPruneSessions(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.sessionPrune, params, timeout: timeout)
    }

    // MARK: - Prompts and queue controls (RPC)

    /// `prompt.cancel` — cancels one queued admission.
    func chatCancelPrompt(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.promptCancel, params, timeout: timeout)
    }

    /// `prompt.steer_queued` / `prompt.cancel` — steers or cancels one queued admission.
    func chatPromptQueueAction(steer: Bool, params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(steer ? ChatCoreMethod.promptSteerQueued : ChatCoreMethod.promptCancel, params, timeout: timeout)
    }

    /// `prompt.resume_queue` — lets the gateway's held queue drain again.
    func chatResumeQueue(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.promptResumeQueue, params, timeout: timeout)
    }

    // MARK: - Config and models (RPC)

    /// `config.get {key, [profile]}` — one config value.
    func chatConfigGet(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.configGet, params, timeout: timeout)
    }

    // MARK: - Bot deliveries (RPC)

    /// `bot_delivery.list` — the profile's pending bot deliveries.
    func chatBotDeliveries(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.botDeliveryList, params, timeout: timeout)
    }

    // MARK: - Attachments (RPC)

    /// `image.attach {session_id, path, [profile]}` — attaches a gateway-side image file to the chat.
    func chatAttachImage(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.imageAttach, params, timeout: timeout)
    }

    /// `image.attach_bytes {session_id, content_base64, filename, [profile]}` — attaches uploaded image bytes.
    func chatAttachImageBytes(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.imageAttachBytes, params, timeout: timeout)
    }

    /// `file.attach {session_id, path, [name], [profile]}` — attaches a gateway-side file to the chat.
    func chatAttachFile(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.fileAttach, params, timeout: timeout)
    }

    /// `image.detach {session_id, path, [profile]}` — detaches a previously attached image.
    func chatDetachImage(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.imageDetach, params, timeout: timeout)
    }

    // MARK: - Bot profiles (RPC, caller-built bodies)

    /// `profiles.create` with a caller-built body (duplicating a profile: `name`, `clone_from`, `description`).
    func chatCreateProfileCopy(_ params: [String: JSONValue], timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.profilesCreate, .object(params), timeout: timeout)
    }

    /// `profiles.set_asset` with a caller-built body (`name`, `asset`, and `data` or `clear`).
    func chatSetProfileAsset(_ params: [String: JSONValue], timeout: Duration) async throws -> JSONValue {
        try await call(ChatCoreMethod.profilesSetAsset, .object(params), timeout: timeout)
    }

    // MARK: - Managed files and chats (REST)

    /// `GET /api/files` — the profile's upload root (`{path}`).
    func chatFilesRoot(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatCorePath.files, query: query, body: nil)
    }

    /// `DELETE /api/files {path, recursive}` — removes a staged folder.
    func chatDeleteFiles(query: [URLQueryItem], body: Data?) async throws -> Data {
        try await rest("DELETE", ChatCorePath.files, query: query, body: body)
    }

    /// `POST /api/files/mkdir {path}` — makes a folder (parents too).
    func chatCreateFolder(body: Data?) async throws -> Data {
        try await rest("POST", ChatCorePath.filesMkdir, query: [], body: body)
    }

    /// `GET /api/profiles/sessions` — a profile's chat list slice.
    func chatProfileSessions(query: [URLQueryItem]) async throws -> Data {
        try await get(ChatCorePath.profileSessions, query)
    }

    /// `DELETE /api/profiles/{name}` — deletes a bot's profile on the gateway.
    func chatDeleteProfile(_ name: String) async throws {
        _ = try await rest("DELETE", ChatCorePath.profile(name), query: [], body: nil)
    }

    /// `POST /api/profiles/{name}/export/download` — streams a portable profile archive.
    func chatExportProfileDownload(profileName: String, body: Data?) async throws -> Data {
        try await rest("POST", ChatCorePath.profileExportDownload(profileName), query: [], body: body)
    }

    // MARK: - Link previews (REST)

    /// `GET /api/git/github-pr` — a GitHub PR's preview metadata.
    func chatGitHubPR(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatCorePath.gitHubPR, query: query, body: nil)
    }

    /// `GET /api/linear/issue` — a Linear issue's preview metadata.
    func chatLinearIssue(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatCorePath.linearIssue, query: query, body: nil)
    }

    // MARK: - UI preferences (REST)

    /// `GET /api/ui-preferences` — the synced UI preferences snapshot.
    func chatReadUiPreferences() async throws -> Data {
        try await rest("GET", ChatCorePath.uiPreferences, query: [], body: nil)
    }

    /// `PATCH /api/ui-preferences {values, seed}` — writes changed UI preferences.
    func chatPatchUiPreferences(body: Data?) async throws -> Data {
        try await rest("PATCH", ChatCorePath.uiPreferences, query: [], body: body)
    }

    // MARK: - InkBot add-on (REST)

    /// `POST /api/plugins/inkbot-bridge/sessions/pr-status` — PR status for a batch of chats.
    func chatPostPRStatus(body: Data?) async throws -> Data {
        try await rest("POST", ChatCorePath.prStatus, query: [], body: body)
    }
}

/// One instance per gateway connection. Preflight is optional and never carries draft or session data.
nonisolated struct ComposerPreflightGate: Sendable {
    private var nextAllowed: TimeInterval = 0

    func allows(at now: TimeInterval) -> Bool { now >= nextAllowed }

    /// Only called immediately before writing a frame. Cancelling the UI delay costs no quota.
    mutating func admit(at now: TimeInterval) -> Bool {
        guard allows(at: now) else { return false }
        nextAllowed = now + 30
        return true
    }

    mutating func backOff(at now: TimeInterval, unsupported: Bool) {
        nextAllowed = max(nextAllowed, now + (unsupported ? 3600 : 120))
    }
}
