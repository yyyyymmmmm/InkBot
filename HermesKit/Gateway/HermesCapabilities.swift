// [gateway-api] Named gateway capabilities, resolved once from the handshake (`gateway.ready` and the
// `client.capabilities` / `client.hello` answer). Features ask `client.hermesCapabilities` instead of reading
// handshake payloads or comparing Hermes version numbers; the rule for each capability lives here only.
//
// Compatibility: Hermes 1.0.0 introduced the session authority together with explicit project membership
// (`project_id` on rows, `project_membership` on `PATCH /api/sessions/{id}`); older gateways advertise none of
// these and keep the folder model (`projects` read from cwd, moves via `session.workspace.move`).

import Foundation

nonisolated struct HermesCapabilities: Sendable, Equatable {
    enum Feature: Hashable, Sendable {
        /// `gateway.ready.session_authority`: session edits go through the session authority; legacy folder moves
        /// (`session.workspace.move`) are refused. Hermes 1.0.0+.
        case sessionAuthority
        /// Explicit project membership. Arrived with the session authority (Hermes 1.0.0); never present without it.
        case projectMembership
        /// Cursor-paged `projects.tree` / `projects.project_sessions` (`project_sessions_paging`). Hermes 1.0.0+.
        case projectSessionsPaging
    }

    private(set) var sessionAuthority = false
    private(set) var projectSessionsPaging = false

    var projectMembership: Bool { sessionAuthority }

    func supports(_ feature: Feature) -> Bool {
        switch feature {
        case .sessionAuthority: return sessionAuthority
        case .projectMembership: return projectMembership
        case .projectSessionsPaging: return projectSessionsPaging
        }
    }

    init(ready: JSONValue?, projectSessionsPaging: Bool = false) {
        sessionAuthority = ready?["session_authority"]?.bool == true
        self.projectSessionsPaging = projectSessionsPaging
    }
}

extension GatewayClient {
    /// [gateway-api] What the connected gateway can do, from the lalatestReady `gateway.ready` and its capabilities answer.
    nonisolated var hermesCapabilities: HermesCapabilities {
        HermesCapabilities(ready: latestReady,
                           projectSessionsPaging: (self as? ProjectSessionsPagingCapable)?.supportsProjectSessionsPaging ?? false)
    }
}
