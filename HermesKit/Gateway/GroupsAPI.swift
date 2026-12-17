// [gateway-api] Groups domain: the hosted group chats Hermes runs on its gateway (`groups.*`, `HostedRooms`) and
// the session verbs one member's turn drives (`session.resume` / `session.create` / `prompt.submit` /
// `session.interrupt`, `GroupTurn`), plus the `config.get` / `config.set` pair a hosted room's approval mode reads
// and writes. Feature code calls these helpers; the wire names stay in `GroupsMethod` (and `HermesMethod` where the
// verb is already named there). Params, timeouts and answer shapes match the calls they replace one for one.

import Foundation

/// Wire names owned by the groups domain: the hosted-room protocol (`groups.*`), the prompt/interrupt verbs of a
/// member's hidden session, and the config verbs of its per-profile approval mode.
nonisolated enum GroupsMethod {
    // Hosted rooms
    static let list = "groups.list"
    static let capabilities = "groups.capabilities"
    static let create = "groups.create"
    static let log = "groups.log"
    static let state = "groups.state"
    static let send = "groups.send"
    static let stop = "groups.stop"
    static let rename = "groups.rename"
    static let membersUpdate = "groups.members.update"
    static let disband = "groups.disband"
    static let approve = "groups.approve"
    static let continueDiscussion = "groups.continue"
    static let context = "groups.context"

    // A member's hidden session (the `group` verbs of GroupTurn)
    static let promptSubmit = "prompt.submit"
    static let sessionInterrupt = "session.interrupt"

    // Per-profile config (a hosted room's `approvals.mode`)
    static let configGet = "config.get"
    static let configSet = "config.set"
}

// MARK: - Hosted rooms (`HostedRooms`)

extension GatewayClient {
    /// `groups.list {profile, limit}` — the hosted rooms one bot profile's gateway holds.
    func listHostedRooms(profile: String, limit: Int = 100, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(GroupsMethod.list, ["profile": .string(profile), "limit": .number(Double(limit))], timeout: timeout)
    }

    /// `groups.capabilities {profile}` — whether this gateway runs a hosted room (driver up, seatable profiles,
    /// methods listed).
    func hostedRoomCapabilities(profile: String, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(GroupsMethod.capabilities, ["profile": .string(profile)], timeout: timeout)
    }

    /// `groups.create {profile, room_id, name, members}` — idempotent by room id.
    func createHostedRoom(profile: String, roomId: String, name: String, members: [JSONValue],
                          timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(GroupsMethod.create, ["profile": .string(profile), "room_id": .string(roomId), "name": .string(name),
                                             "members": .array(members)], timeout: timeout)
    }

    /// `groups.log {profile, room_id, since_seq, limit}` — one page of the room's append-only log after `sinceSeq`.
    func hostedRoomLog(profile: String, roomId: String, sinceSeq: Int, limit: Int = 200,
                       timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(GroupsMethod.log, ["profile": .string(profile), "room_id": .string(roomId),
                                          "since_seq": .number(Double(sinceSeq)), "limit": .number(Double(limit))],
                       timeout: timeout)
    }

    /// `groups.state {profile, room_id}` — the room's running state, driver status and pending actions.
    func hostedRoomState(profile: String, roomId: String, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        try await call(GroupsMethod.state, ["profile": .string(profile), "room_id": .string(roomId)], timeout: timeout)
    }

    /// `groups.send {profile, room_id, event_id, payload: {text, thread_id}}` — your message into the room.
    func sendHostedRoomMessage(profile: String, roomId: String, eventId: String, text: String, threadId: String,
                               timeout: Duration = .seconds(30)) async throws -> JSONValue {
        try await call(GroupsMethod.send, ["profile": .string(profile), "room_id": .string(roomId), "event_id": .string(eventId),
                                           "payload": ["text": .string(text), "thread_id": .string(threadId)]],
                       timeout: timeout)
    }

    /// `groups.stop {profile, room_id, cancel_id}` — cancel the room's work in flight.
    func stopHostedRoom(profile: String, roomId: String, cancelId: String, timeout: Duration = .seconds(20)) async throws {
        _ = try await call(GroupsMethod.stop, ["profile": .string(profile), "room_id": .string(roomId),
                                              "cancel_id": .string(cancelId)], timeout: timeout)
    }

    /// `groups.rename {profile, room_id, event_id, name}` — the answer's `room.name` is the name kept.
    func renameHostedRoom(profile: String, roomId: String, eventId: String, name: String,
                          timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(GroupsMethod.rename, ["profile": .string(profile), "room_id": .string(roomId),
                                             "event_id": .string(eventId), "name": .string(name)], timeout: timeout)
    }

    /// `groups.members.update {profile, room_id, event_id, expected_revision, members}` — replace an idle room's
    /// local roster, keeping the room and its history.
    func updateHostedRoomMembers(profile: String, roomId: String, eventId: String, expectedRevision: Int,
                                 members: [JSONValue], timeout: Duration = .seconds(20)) async throws -> JSONValue {
        try await call(GroupsMethod.membersUpdate, ["profile": .string(profile), "room_id": .string(roomId),
                                                    "event_id": .string(eventId),
                                                    "expected_revision": .number(Double(expectedRevision)),
                                                    "members": .array(members)], timeout: timeout)
    }

    /// `groups.disband {profile, room_id, cancel_id}` — the room is gone from the gateway.
    func disbandHostedRoom(profile: String, roomId: String, cancelId: String, timeout: Duration = .seconds(30)) async throws {
        _ = try await call(GroupsMethod.disband, ["profile": .string(profile), "room_id": .string(roomId),
                                                 "cancel_id": .string(cancelId)], timeout: timeout)
    }

    /// `groups.approve {profile, room_id, member_id, task_id, execution_generation, choice, request_id}` — answers a
    /// member's pending approval in a hosted room.
    func approveHostedRoomAction(profile: String, roomId: String, memberId: String, taskId: String,
                                 executionGeneration: Int, choice: String, requestId: String,
                                 timeout: Duration = .seconds(20)) async throws {
        _ = try await call(GroupsMethod.approve, ["profile": .string(profile), "room_id": .string(roomId),
                                                 "member_id": .string(memberId), "task_id": .string(taskId),
                                                 "execution_generation": .number(Double(executionGeneration)),
                                                 "choice": .string(choice), "request_id": .string(requestId)],
                           timeout: timeout)
    }

    /// `groups.continue {profile, room_id, discussion_event_id}` — resume a discussion paused at its round limit.
    func continueHostedRoomDiscussion(profile: String, roomId: String, discussionEventId: String,
                                      timeout: Duration = .seconds(20)) async throws {
        _ = try await call(GroupsMethod.continueDiscussion, ["profile": .string(profile), "room_id": .string(roomId),
                                                            "discussion_event_id": .string(discussionEventId)],
                           timeout: timeout)
    }

    /// `groups.context {profile, room_id, event_id, purpose, notes, routing?, lead_member_id?}` — saves the room's
    /// purpose, shared notes and routing.
    func saveHostedRoomContext(profile: String, roomId: String, eventId: String, purpose: String, notes: String,
                               routing: String? = nil, leadMemberId: String? = nil,
                               timeout: Duration = .seconds(20)) async throws -> JSONValue {
        var params: [String: JSONValue] = [
            "profile": .string(profile),
            "room_id": .string(roomId),
            "event_id": .string(eventId),
            "purpose": .string(purpose),
            "notes": .string(notes),
        ]
        if let routing, !routing.isEmpty { params["routing"] = .string(routing) }
        if let leadMemberId { params["lead_member_id"] = .string(leadMemberId) }
        return try await call(GroupsMethod.context, .object(params), timeout: timeout)
    }

    /// `config.get {key, profile}` — one profile's config value (`profile` is sent only when not empty).
    func profileConfigValue(key: String, profile: String, timeout: Duration = .seconds(15)) async throws -> JSONValue {
        var params: [String: JSONValue] = ["key": .string(key)]
        if !profile.isEmpty { params["profile"] = .string(profile) }
        return try await call(GroupsMethod.configGet, .object(params), timeout: timeout)
    }

    /// `config.set {key, value, profile}` — sets one profile's config value (`profile` is sent only when not empty).
    func setProfileConfigValue(key: String, value: String, profile: String,
                               timeout: Duration = .seconds(15)) async throws -> JSONValue {
        var params: [String: JSONValue] = ["key": .string(key), "value": .string(value)]
        if !profile.isEmpty { params["profile"] = .string(profile) }
        return try await call(GroupsMethod.configSet, .object(params), timeout: timeout)
    }

    // MARK: - A member's hidden session (`GroupTurn`)

    /// `session.resume {session_id, profile, omit_messages?}` — the session's runtime id, busy fields and transcript.
    func resumeGroupSession(sessionId: String, profile: String, omitMessages: Bool,
                            timeout: Duration) async throws -> JSONValue {
        var params: [String: JSONValue] = ["session_id": .string(sessionId), "profile": .string(profile)]
        if omitMessages { params["omit_messages"] = true }
        return try await call(HermesMethod.sessionResume, .object(params), timeout: timeout)
    }

    /// `session.create {profile, title, hidden, room_plumbing, follow_profile_config, idempotency_key}` — a member's
    /// hidden session (idempotent by key).
    func createGroupSession(_ params: JSONValue, timeout: Duration) async throws -> JSONValue {
        try await call(HermesMethod.sessionCreate, params, timeout: timeout)
    }

    /// `prompt.submit {session_id, text, profile}` — puts a member's prompt into its hidden session.
    func submitGroupPrompt(sessionId: String, profile: String, text: String, timeout: Duration) async throws -> JSONValue {
        try await call(GroupsMethod.promptSubmit, ["session_id": .string(sessionId), "profile": .string(profile),
                                                   "text": .string(text)], timeout: timeout)
    }

    /// `session.interrupt {session_id, profile}` — cancels the turn of a session's live runtime id.
    func interruptGroupSession(sessionId: String, profile: String, timeout: Duration) async throws -> JSONValue {
        try await call(GroupsMethod.sessionInterrupt, ["session_id": .string(sessionId), "profile": .string(profile)],
                       timeout: timeout)
    }
}
