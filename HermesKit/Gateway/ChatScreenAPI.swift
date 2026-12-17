// [gateway-api] Chat, screen and workspace domain: the chat workspace's file/git reads (`ChatWorkspace`), the live
// chat's session/prompt RPCs (`LiveChatSession`), the display screen RPCs (`ScreenSession`) and the MCP catalog routes
// (`McpCatalog`). Wire names and paths stay in `ChatScreenWire` here; feature code calls these typed helpers.

import Foundation

nonisolated enum ChatScreenWire {
    // Chat workspace (REST)
    static let fsList = "/api/fs/list"
    static let fsReadText = "/api/fs/read-text"
    static let fsRename = "/api/fs/rename"
    static let fsStat = "/api/fs/stat"
    static let gitReviewList = "/api/git/review/list"
    static let gitReviewDiff = "/api/git/review/diff"
    static let status = "/api/status"

    // MCP catalog (REST)
    static let mcpCatalog = "/api/mcp/catalog"
    static let mcpCatalogInstall = "/api/mcp/catalog/install"
    /// A background action's progress (`GET /api/actions/{action}/status`); the action name is sent as the gateway
    /// returned it (no extra percent-encoding).
    static func actionStatus(_ action: String) -> String { "/api/actions/" + action + "/status" }

    // Live chat (RPC)
    static let promptSubmit = "prompt.submit"
    static let sessionActiveList = "session.active_list"
    static let sessionInterrupt = "session.interrupt"

    // Screen (RPC)
    static let displayStatus = "display.status"
    static let displayObserve = "display.observe"
    static let displayStart = "display.start"
    static let displayLeaseAcquire = "display.lease.acquire"
    static let displayLeaseRelease = "display.lease.release"
}

/// The two `display.lease.*` RPCs the screen sends (acquire on Take over, release on Hand back).
nonisolated enum ScreenLeaseVerb: Sendable {
    case acquire, release

    var method: String {
        switch self {
        case .acquire: return ChatScreenWire.displayLeaseAcquire
        case .release: return ChatScreenWire.displayLeaseRelease
        }
    }
}

extension GatewayClient {
    // MARK: Chat workspace (REST)

    /// `GET /api/fs/list` — a folder's entries.
    func chatWorkspaceFiles(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.fsList, query: query, body: nil)
    }
    /// `GET /api/fs/read-text` — a text file's contents.
    func chatWorkspaceFileText(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.fsReadText, query: query, body: nil)
    }
    /// `GET /api/git/review/list` — uncommitted changes in a folder.
    func chatWorkspaceChanges(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.gitReviewList, query: query, body: nil)
    }
    /// `GET /api/git/review/diff` — one changed file's diff.
    func chatWorkspaceDiff(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.gitReviewDiff, query: query, body: nil)
    }
    /// `POST /api/fs/rename` — rename a workspace file or directory in place.
    func chatWorkspaceRename(query: [URLQueryItem], body: Data?) async throws -> Data {
        try await rest("POST", ChatScreenWire.fsRename, query: query, body: body)
    }
    /// `GET /api/fs/stat` — file change metadata without reading bytes.
    func chatWorkspaceFileStat(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.fsStat, query: query, body: nil)
    }
    /// `GET /api/status` — gateway feature flags.
    func chatWorkspaceStatus(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.status, query: query, body: nil)
    }

    // MARK: MCP catalog (REST)

    /// `GET /api/mcp/catalog` — the gateway's bundled MCP catalog.
    func mcpCatalog(query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.mcpCatalog, query: query, body: nil)
    }
    /// `POST /api/mcp/catalog/install` — install one catalog entry (may start a background action).
    func mcpCatalogInstall(query: [URLQueryItem], body: Data?) async throws -> Data {
        try await rest("POST", ChatScreenWire.mcpCatalogInstall, query: query, body: body)
    }
    /// `GET /api/actions/{action}/status` — a catalog install action's progress.
    func mcpCatalogActionStatus(_ action: String, query: [URLQueryItem]) async throws -> Data {
        try await rest("GET", ChatScreenWire.actionStatus(action), query: query, body: nil)
    }

    // MARK: Live chat (RPC)

    /// `prompt.submit` — sends a prompt to the chat's runtime.
    func chatSubmitPrompt(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.promptSubmit, params, timeout: timeout)
    }
    /// `session.active_list` — the gateway's active sessions snapshot.
    func chatActiveSessions(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.sessionActiveList, params, timeout: timeout)
    }
    /// `session.interrupt` — stops the running turn on the chat's runtime.
    func chatInterruptSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.sessionInterrupt, params, timeout: timeout)
    }

    // MARK: Screen (RPC)

    /// `display.status` — the screen's status for a profile.
    func screenStatus(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.displayStatus, params, timeout: timeout)
    }
    /// `display.observe` — subscribes this viewer for the screen's stream ticket.
    func screenObserve(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.displayObserve, params, timeout: timeout)
    }
    /// `display.start` — starts the screen on the gateway computer.
    func screenStart(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ChatScreenWire.displayStart, params, timeout: timeout)
    }
    /// `display.lease.acquire` / `display.lease.release` — takes or hands back control of the screen.
    func screenLease(_ verb: ScreenLeaseVerb, params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(verb.method, params, timeout: timeout)
    }
}
