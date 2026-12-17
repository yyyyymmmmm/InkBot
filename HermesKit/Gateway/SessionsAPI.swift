// [gateway-api] Session verbs and the project-membership edit. Hermes 1.0.0+ (session authority) files a chat into
// a project by explicit membership metadata (`PATCH /api/sessions/{id}` `project_membership`); older gateways move
// the working folder instead (`session.workspace.move`). Callers ask `client.hermesCapabilities.projectMembership`.

import Foundation

/// The three states of the gateway's `ProjectMembershipEdit` (`extra="forbid"` on the wire: only these keys).
nonisolated enum ProjectMembershipState: String, Sendable, Equatable {
    /// In a saved project; `project_id` names it.
    case assigned
    /// Taken out of every project (Home); folder inference does not put it back.
    case detached
    /// Folder rule only: the gateway infers the project from the chat's cwd.
    case auto
}

/// [project-membership] One explicit membership edit (Hermes 1.0.0+, `project_membership` on the session PATCH).
nonisolated struct ProjectMembershipEdit: Sendable, Equatable {
    var state: ProjectMembershipState
    /// Required for `.assigned`; omitted otherwise.
    var projectId: String? = nil

    static func assigned(_ projectId: String) -> ProjectMembershipEdit { ProjectMembershipEdit(state: .assigned, projectId: projectId) }
    static let detached = ProjectMembershipEdit(state: .detached)
    static let auto = ProjectMembershipEdit(state: .auto)

    /// The PATCH body value: `{state}` or `{state: "assigned", project_id}`.
    var wire: JSONValue {
        var edit: [String: JSONValue] = ["state": .string(state.rawValue)]
        if state == .assigned, let projectId { edit["project_id"] = .string(projectId) }
        return .object(edit)
    }
}

extension ProjectMembershipEdit {
    /// The `PATCH /api/sessions/{id}` fields that carry this edit (`SessionWrite.patch` adds the fence and profile).
    var fields: [String: JSONValue] { [HermesField.projectMembership: wire] }
}

extension GatewayClient {
    /// `session.mutate` — one operation of the session authority (`rename`, `branch`, `model`, `workspace`, …).
    func mutateSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(HermesMethod.sessionMutate, params, timeout: timeout)
    }

    /// `session.resume` — the chat's owner id and snapshot (the authority's form of `session.activate`).
    func resumeSession(_ params: JSONValue, timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(HermesMethod.sessionResume, params, timeout: timeout)
    }

    /// Legacy folder move (`session.workspace.move {cwd, session_key, profile}`): gateways WITHOUT session authority
    /// (Hermes < 1.0.0) only — 1.0.0+ refuses it. The answer's `cwd` is where the chat now works.
    func moveSessionFolder(_ cwd: String, sessionKey: String, profile: String) async throws -> JSONValue {
        try await call(HermesMethod.sessionWorkspaceMove,
                       ["cwd": .string(cwd), "session_key": .string(sessionKey), "profile": .string(profile)],
                       timeout: .seconds(30))
    }
}
