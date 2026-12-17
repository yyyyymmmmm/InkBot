// [gateway-api] Project verbs (`projects.*`) the app uses. Feature code calls these helpers; the wire names live
// in `HermesMethod`. Works unchanged on Hermes 0.x (folder projects) and 1.0.0+ (saved projects with explicit
// membership): the gateway itself decides how sessions are grouped.

import Foundation

extension GatewayClient {
    /// `projects.tree` — the projects of a profile (saved and auto-discovered).
    func projectsTree(_ params: JSONValue) async throws -> JSONValue {
        try await call(HermesMethod.projectsTree, params, timeout: .seconds(20))
    }

    /// [v1.0.0] Cursor-paged lanes/sessions of one project (`projects.project_sessions`).
    func projectSessionsPage(_ params: JSONValue) async throws -> JSONValue {
        try await call(HermesMethod.projectsProjectSessions, params, timeout: .seconds(20))
    }

    /// `projects.create {name, folders, use: false, profile}` — a saved project rooted at `folder`.
    func createProject(name: String, folder: String, profile: String) async throws -> JSONValue {
        try await call(HermesMethod.projectsCreate,
                       ["name": .string(name), "folders": [.string(folder)], "use": false, "profile": .string(profile)],
                       timeout: .seconds(30))
    }

    /// `projects.update {id, name, profile}` — rename a saved project.
    func renameProject(id: String, name: String, profile: String) async throws {
        _ = try await call(HermesMethod.projectsUpdate,
                           ["id": .string(id), "name": .string(name), "profile": .string(profile)], timeout: .seconds(30))
    }

    /// `projects.delete {id, profile}` — delete a saved project (its chats and folder stay on the gateway computer).
    func deleteProject(id: String, profile: String) async throws {
        _ = try await call(HermesMethod.projectsDelete, ["id": .string(id), "profile": .string(profile)], timeout: .seconds(30))
    }
}
