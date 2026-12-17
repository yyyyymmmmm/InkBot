// [gateway-api] Activity and server-request domain: the runtime reads `ActivityStore` polls (`subagent.*`,
// `agents.list`, `delegation.status`, `session.control*`) and the calls `ServerRequestCenter` makes for the gateway's
// open requests (`session.events.since`, `approval.*`, `clarify.*`, `vault.add`). Wire names stay private to this
// file; callers build the params and pass their own timeout where the store tunes it.

import Foundation

/// RPC names used by `ActivityStore` (private to this file).
private enum ActivityMethod {
    static let subagentList = "subagent.list"
    static let subagentTail = "subagent.tail"
    static let delegationStatus = "delegation.status"
    static let agentsList = "agents.list"
    static let subagentRoster = "subagent.roster"
    static let sessionControlRead = "session.control.read"
    static let sessionControl = "session.control"
    static let subagentSteer = "subagent.steer"
    static let subagentInterrupt = "subagent.interrupt"
}

/// RPC names used by `ServerRequestCenter` (private to this file).
private enum ServerRequestMethod {
    static let sessionEventsSince = "session.events.since"
    static let approvalPending = "approval.pending"
    static let clarifyRespond = "clarify.respond"
    static let approvalReceived = "approval.received"
    static let approvalRespond = "approval.respond"
    static let clarifyLock = "clarify.lock"
    static let vaultAdd = "vault.add"
}

extension GatewayClient {
    // MARK: Activity (ActivityStore)

    /// `subagent.list` — the chat's running and finished subagents.
    func subagentList(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.subagentList, params, timeout: timeout)
    }

    /// `subagent.tail` — the open child's latest output.
    func subagentTail(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.subagentTail, params, timeout: timeout)
    }

    /// `delegation.status` — the live delegations of a profile (stale-claim check).
    func delegationStatus(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.delegationStatus, params, timeout: timeout)
    }

    /// `agents.list` — the gateway's running agent processes (`[offline]` background-process claims).
    func agentsList(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.agentsList, params, timeout: timeout)
    }

    /// `subagent.roster` — a profile's stored chats with live children (fallback when `agents.list` is absent).
    func subagentRoster(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.subagentRoster, params, timeout: timeout)
    }

    /// `session.control.read` — the chat's goal control snapshot.
    func sessionControlRead(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.sessionControlRead, params, timeout: timeout)
    }

    /// `session.control` — one goal action of a chat.
    func runSessionControl(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.sessionControl, params, timeout: timeout)
    }

    /// `subagent.steer` — queue a message for a running child.
    func steerSubagent(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.subagentSteer, params, timeout: timeout)
    }

    /// `subagent.interrupt` — stop a running child.
    func interruptSubagent(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ActivityMethod.subagentInterrupt, params, timeout: timeout)
    }

    // MARK: Server requests (ServerRequestCenter)

    /// `session.events.since` with the highest `last_seen`: replays missed frames (and the authoritative open requests).
    func probeSessionEvents(_ params: JSONValue, timeout: Duration = .seconds(10)) async throws -> JSONValue {
        try await call(ServerRequestMethod.sessionEventsSince, params, timeout: timeout)
    }

    /// `approval.pending` — the queue-only approvals waiting for a session.
    func approvalPending(_ params: JSONValue, timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(ServerRequestMethod.approvalPending, params, timeout: timeout)
    }

    /// `clarify.respond` — a shared clarify question's answer (`[authority]`).
    func respondClarify(_ params: JSONValue, timeout: Duration) async throws {
        _ = try await call(ServerRequestMethod.clarifyRespond, params, timeout: timeout)
    }

    /// `approval.received` — tells the gateway the approval card is visible on screen.
    func markApprovalReceived(_ params: JSONValue, timeout: Duration = .seconds(10)) async throws {
        _ = try await call(ServerRequestMethod.approvalReceived, params, timeout: timeout)
    }

    /// `approval.respond` — answers a queue-backed approval.
    func respondApproval(_ params: JSONValue, timeout: Duration) async throws {
        _ = try await call(ServerRequestMethod.approvalRespond, params, timeout: timeout)
    }

    /// `clarify.lock` — answers one question of a clarify request.
    func lockClarify(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(ServerRequestMethod.clarifyLock, params, timeout: timeout)
    }

    /// `vault.add` — saves a login into the bot profile's vault.
    func vaultAdd(_ params: JSONValue, timeout: Duration = .seconds(30)) async throws {
        _ = try await call(ServerRequestMethod.vaultAdd, params, timeout: timeout)
    }
}
