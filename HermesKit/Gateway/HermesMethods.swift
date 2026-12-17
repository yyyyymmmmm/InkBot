// [gateway-api] The one place that names the Hermes gateway methods and REST paths this app speaks.
// Feature code calls the typed helpers in this folder (`ProjectsAPI.swift`, `SessionsAPI.swift`) instead of
// spelling wire strings itself; `scripts/gateway-lint.py` refuses new raw `.call("…")` / `rest(…, "/api/…")`
// outside `HermesKit/Gateway/`. When Hermes renames or replaces an endpoint, this file is the only edit.

import Foundation

nonisolated enum HermesMethod {
    // Projects (Hermes 0.x folder model and 1.0.0+ explicit membership use the same verbs)
    static let projectsTree = "projects.tree"
    static let projectsProjectSessions = "projects.project_sessions"
    static let projectsCreate = "projects.create"
    static let projectsUpdate = "projects.update"
    static let projectsDelete = "projects.delete"
    static let projectsAddFolder = "projects.add_folder"
    static let projectsRemoveFolder = "projects.remove_folder"
    static let projectsArchive = "projects.archive"
    static let projectsRestore = "projects.restore"
    static let projectsSetPrimary = "projects.set_primary"
    static let projectsDiscoverRepos = "projects.discover_repos"
    static let projectsRecordRepos = "projects.record_repos"

    // Capabilities: tools/actions, MCP, skills, plugins, config
    static let reloadMcp = "reload.mcp"
    static let mcpServersList = "mcp.servers.list"
    static let mcpServersStatus = "mcp.servers.status"
    static let mcpServersAdd = "mcp.servers.add"
    static let mcpServersRemove = "mcp.servers.remove"
    static let mcpServersProbe = "mcp.servers.test"
    static let mcpOAuthStart = "mcp.servers.oauth.start"
    static let mcpOAuthCallback = "mcp.servers.oauth.callback"
    static let mcpOAuthPoll = "mcp.servers.oauth.poll"
    static let mcpOAuthCancel = "mcp.servers.oauth.cancel"
    static let pluginsManage = "plugins.manage"

    // Sessions
    static let sessionResume = "session.resume"
    static let sessionMutate = "session.mutate"
    static let sessionCreate = "session.create"
    /// Legacy folder move: gateways WITHOUT session authority (Hermes < 1.0.0) only; 1.0.0+ refuses it.
    static let sessionWorkspaceMove = "session.workspace.move"
}

/// [gateway-api] Wire field names of the migrated slice (session PATCH body and row decoding).
nonisolated enum HermesField {
    static let projectId = "project_id"
    static let projectMembership = "project_membership"
}

nonisolated enum HermesPath {
    static let sessions = "/api/sessions"
    static let sessionsSearch = "/api/sessions/search"

    static func session(_ id: String) -> String { sessions + "/" + HistoryRequest.encodePathSegment(id) }
    static func sessionMutationSnapshot(_ id: String) -> String { session(id) + "/mutation-snapshot" }

    // Capabilities (REST)
    static let config = "/api/config"
    static let logs = "/api/logs"
    static let skills = "/api/skills"
    static let skillsHubOfficial = "/api/skills/hub/official"
    static let skillsHubSearch = "/api/skills/hub/search"
    static let skillsHubUpdates = "/api/skills/hub/updates"
    static let skillsHubUpdate = "/api/skills/hub/update"
    static let skillsHubInstall = "/api/skills/hub/install"
    static let skillsHubUninstall = "/api/skills/hub/uninstall"
    static let skillsContent = "/api/skills/content"
    static let skillsToggle = "/api/skills/toggle"
    static let skillsLock = "/api/skills/lock"

    /// A path segment for the gateway's FastAPI routes (`{name}` parameters).
    static func segment(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))) ?? raw
    }
    static func actionStatus(_ name: String) -> String { "/api/actions/" + segment(name) + "/status" }
    static func toolsetPostSetup(_ toolset: String) -> String { "/api/tools/toolsets/" + segment(toolset) + "/post-setup" }
    static func mcpServerEnabled(_ name: String) -> String { "/api/mcp/servers/" + segment(name) + "/enabled" }
    static func mcpServerTools(_ name: String) -> String { "/api/mcp/servers/" + segment(name) + "/tools" }
    /// A slash-delimited server name is encoded segment by segment (FastAPI `{name:path}` routes).
    static func mcpServerAuth(_ path: String) -> String {
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false).map { segment(String($0)) }.joined(separator: "/")
        return "/api/mcp/servers/" + encoded + "/auth"
    }
    static func mcpOAuthFlow(_ id: String) -> String { "/api/mcp/oauth/flows/" + segment(id) }

    static let analyticsUsage = "/api/analytics/usage"
    static let env = "/api/env"
    static let envReveal = "/api/env/reveal"
    static let toolsets = "/api/tools/toolsets"
    static func toolset(_ name: String) -> String { toolsets + "/" + segment(name) }
    static func toolsetConfig(_ name: String) -> String { toolset(name) + "/config" }
    static func toolsetProvider(_ name: String) -> String { toolset(name) + "/provider" }
    static func toolsetModels(_ name: String) -> String { toolset(name) + "/models" }
    static func toolsetModel(_ name: String) -> String { toolset(name) + "/model" }
    static let terminalBackends = "/api/tools/terminal/backends"
    static let terminalBackend = "/api/tools/terminal/backend"
}
