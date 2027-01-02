// The ActivityStore against a scripted client (docs/spec/1x-activity.md §3.2, §4.4, §5, §6): event rules, reads,
// strict params, the stale-claim check, goal actions, and the live chat's reasoning timing.

import Foundation
import Synchronization
import Testing
@testable import InkBot

@MainActor
@Suite("Activity · store", .serialized)
struct ActivityStoreTests {
    let client = FakeGatewayClient()
    let store: ActivityStore
    let rid = "5cc537d1"

    init() {
        store = ActivityStore(client: client, frameMode: .manual)
        store.listBase = 0.05
        store.listMax = 0.2
        store.staleSettle = 0.01
        store.stalePoll = 60
        store.start()
    }

    func event(_ type: String, _ payload: JSONValue, sid: String? = nil) {
        store.handle(GatewayEvent(type: type, sessionId: sid ?? rid, seq: nil, payload: payload))
    }

    @Test func subagentEventsBuildTheRosterAndStopClearsIt() {
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        event("subagent.start", ["goal": "Read", "task_count": 1, "task_index": 0, "subagent_id": "sa_1", "status": "running"])
        event("subagent.tool", ["goal": "Read", "task_count": 1, "task_index": 0, "subagent_id": "sa_1", "tool_name": "read_file", "tool_preview": "A.md"])
        #expect(store.activity(rid).liveSubagents.count == 1)
        #expect(store.hasLiveWork(profile: "default"))
        store.stopped(runtimeId: rid)
        #expect(store.activity(rid).subagents.isEmpty)
        // Late frames of the stopped turn are dropped until the next send.
        event("subagent.start", ["goal": "Late", "task_count": 1, "task_index": 0, "subagent_id": "sa_2"])
        #expect(store.activity(rid).subagents.isEmpty)
        store.setInterrupted(runtimeId: rid, false)
        event("subagent.start", ["goal": "Next", "task_count": 1, "task_index": 0, "subagent_id": "sa_3"])
        #expect(store.activity(rid).subagents.count == 1)
    }

    @Test func eventsForUnboundChatsAreIgnoredAndRemintMovesState() {
        event("subagent.start", ["goal": "x", "task_count": 1, "task_index": 0, "subagent_id": "a"], sid: "other")
        #expect(store.activity("other").subagents.isEmpty)
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        event("subagent.start", ["goal": "x", "task_count": 1, "task_index": 0, "subagent_id": "a"])
        store.bind(runtimeId: "aaaa0001", profile: "default", storedId: "s1")
        #expect(store.activity("aaaa0001").subagents.count == 1)
        #expect(!store.isBound(rid))
    }

    @Test func delegateStandInsUntilANativeEvent() {
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        event("message.start", .null)
        event("tool.start", ["tool_id": "call_d1", "name": "delegate_task", "args": ["tasks": [["goal": "A"], ["goal": "B"]]]])
        #expect(store.activity(rid).subagents.map(\.id) == ["delegate-tool:call_d1:0", "delegate-tool:call_d1:1"])
        event("subagent.start", ["goal": "A", "task_count": 2, "task_index": 0, "subagent_id": "sa_1", "status": "running"])
        #expect(store.activity(rid).subagents.map(\.id) == ["sa_1"])
        #expect(store.activity(rid).nativeSubagentEvents)
    }

    @Test func todoEventsRevisionsAndTurnEnd() {
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        event("todo.updated", ["todos": [["id": "1", "content": "Read", "status": "in_progress"], ["id": "2", "content": "Write", "status": "pending"]], "revision": 1])
        #expect(store.activity(rid).liveTodos?.count == 2)
        event("todo.updated", ["todos": [["id": "1", "content": "Read", "status": "completed"]], "revision": 3])
        event("todo.updated", ["todos": [["id": "1", "content": "Read", "status": "pending"]], "revision": 2])
        #expect(store.activity(rid).liveTodos?.first?.status == .completed)
        var clock = Date().timeIntervalSince1970
        store.now = { clock }
        clock += 5
        store.expireTodos()
        #expect(store.activity(rid).liveTodos == nil)
        #expect(store.activity(rid).retainedTodos.count == 1)
        event("tool.start", ["name": "todo", "args": ["todos": [["id": "9", "content": "Plan", "status": "in_progress"]]]])
        #expect(store.activity(rid).liveTodos?.first?.id == "9")
        event("message.complete", ["text": "done"])
        #expect(store.activity(rid).liveTodos == nil)
    }

    @Test func toolIntentDoesNotFinishClearOrReplaceTheConfirmedPlan() {
        store.bind(runtimeId: rid, profile: "default", storedId: "plan")
        let original: JSONValue = [["id": "a", "content": "Read", "status": "in_progress"]]
        let done: JSONValue = [["id": "a", "content": "Read", "status": "completed"]]
        event("todo.updated", ["todos": original, "revision": 4])
        event("tool.start", ["name": "todo", "tool_id": "write", "args": ["merge": true,
            "todos": [["id": "a", "status": "completed"]]]])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        event("tool.complete", ["name": "todo", "tool_id": "write", "todos": done, "revision": 5, "is_error": true])
        event("tool.start", ["name": "todo_list", "tool_id": "clear", "args": ["todos": []]])
        #expect(store.activity(rid).liveTodos?.count == 1)
        event("tool.complete", ["name": "todo_list", "tool_id": "clear", "is_error": false,
                                "result": #"{"success":false,"todos":[],"revision":5}"#])
        event("todo.updated", ["revision": 5])
        event("todo.updated", ["revision": 5, "todos": [["id": "a", "content": "Read", "status": "completed"],
                                                         ["id": "b", "status": "pending"]]])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        #expect(store.activity(rid).retainedTodos.first?.status == .inProgress)
        event("tool.complete", ["name": "todo", "todos": done, "revision": 5, "is_error": false])
        #expect(store.activity(rid).liveTodos?.first?.status == .completed)
        event("todo.updated", ["todos": original, "revision": 5])
        event("tool.complete", ["name": "todo", "todos": original, "is_error": false])
        #expect(store.activity(rid).liveTodos?.first?.status == .completed)
    }

    @Test func firstPlanPreviewCanRollBackAndLegacyAcknowledgementMustMatch() {
        store.bind(runtimeId: rid, profile: "default", storedId: "plan")
        let draft: JSONValue = ["name": "todo", "tool_id": "a",
                                "args": ["todos": [["id": "1", "content": "Verify", "status": "pending"]]]]
        event("tool.start", draft)
        #expect(store.activity(rid).liveTodos?.first?.status == .pending)
        #expect(store.activity(rid).retainedTodos.isEmpty)
        event("tool.complete", ["tool_id": "a", "is_error": true])
        #expect(store.activity(rid).liveTodos == nil)
        event("tool.start", draft)
        event("tool.complete", ["tool_id": "a", "is_error": false])
        #expect(store.activity(rid).retainedTodos.first?.status == .pending)
        event("tool.start", ["tool_id": "b", "name": "todo", "args": ["merge": true,
            "todos": [["id": "1", "status": "completed"]]]])
        event("tool.complete", ["name": "todo", "tool_id": "a", "is_error": false])
        #expect(store.activity(rid).liveTodos?.first?.status == .pending)
        event("tool.complete", ["tool_id": "b", "result": ["success": true]])
        #expect(store.activity(rid).liveTodos?.first?.status == .completed)
        #expect(store.activity(rid).liveTodos?.first?.content == "Verify")
    }

    @Test func terminalForAnotherTurnCannotSettleCurrentPlan() {
        store.bind(runtimeId: rid, profile: "default", storedId: "plan")
        event("gateway.ready", ["replay_epoch": "epoch-a"])
        let first: JSONValue = ["todos": [["id": "1", "content": "First", "status": "in_progress"]], "revision": 1]
        let next: JSONValue = ["todos": [["id": "2", "content": "Next", "status": "in_progress"]], "revision": 2]
        func frame(_ type: String, _ generation: Int, _ payload: JSONValue, _ seq: Int) {
            store.handle(GatewayEvent(type: type, sessionId: rid, seq: seq, payload: payload, generation: generation))
        }
        frame("message.start", 1, ["admission_id": "one"], 1)
        frame("todo.updated", 1, first, 2)
        frame("message.start", 2, ["admission_id": "two"], 3)
        store.applyResume(["execution_generation": 2, "running": true, "todo_state": first], runtimeId: rid)
        #expect(store.activity(rid).liveTodos == nil)
        frame("todo.updated", 2, next, 4)
        frame("message.complete", 1, [:], 5)
        frame("message.complete", 2, ["outcome": "steered", "admission_id": "queued"], 6)
        event("message.complete", ["outcome": "cancelled", "admission_id": "queued"])
        frame("todo.updated", 1, ["todos": [], "revision": 3], 7)
        frame("todo.updated", 2, ["todos": [], "revision": 3], 3)
        store.applyResume(["execution_generation": 1, "running": false], runtimeId: rid)
        #expect(store.activity(rid).liveTodos?.first?.content == "Next")
        frame("message.complete", 2, ["admission_id": "two"], 8)
        frame("todo.updated", 2, ["todos": [], "revision": 3], 9)
        #expect(store.activity(rid).liveTodos == nil)
        #expect(store.activity(rid).retainedTodos.first?.content == "Next")
        event("gateway.ready", ["replay_epoch": "epoch-b"])
        frame("message.start", 1, [:], 1)
        frame("todo.updated", 1, ["todos": [], "revision": 3], 2)
        #expect(store.activity(rid).retainedTodos.isEmpty)
    }

    @Test func repeatedCompletionDoesNotExtendTheLingerAndNewerClearRemovesTheCard() {
        store.bind(runtimeId: rid, profile: "default", storedId: "plan")
        var clock = 100.0
        store.now = { clock }
        event("tool.complete", ["name": "todo_list", "is_error": false,
                                "result": #"{"todos":[{"id":"1","content":"Verify","status":"completed"}],"revision":3}"#])
        #expect(store.activity(rid).liveTodos?.first?.status == .completed)
        clock += 3
        event("todo.updated", ["revision": 3, "todos": [["id": "1", "content": "Verify", "status": "completed"]]])
        clock += 2
        store.expireTodos()
        #expect(store.activity(rid).liveTodos == nil)
        #expect(store.activity(rid).retainedTodos.count == 1)
        event("todo.updated", ["revision": 4, "todos": []])
        #expect(store.activity(rid).liveTodos == nil)
        #expect(store.activity(rid).retainedTodos.isEmpty)
    }

    @Test func deferredPlanUsesOneInnerCallAndTheOuterAcknowledgement() {
        store.bind(runtimeId: rid, profile: "default", storedId: "plan")
        let initial: JSONValue = [["id": "1", "content": "Verify", "status": "in_progress"]]
        let done: JSONValue = [["id": "1", "content": "Verify", "status": "completed"]]
        let call: JSONValue = ["name": "todo_list", "arguments": ["todos": initial]]
        let wrapped: JSONValue = ["calls": [call]]
        event("tool.start", ["name": "tool_call", "tool_id": "a", "args": wrapped])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        event("tool.complete", ["name": "tool_call", "tool_id": "a", "is_error": false,
                                "result": ["todos": initial, "revision": 1]])
        #expect(store.activity(rid).retainedTodos.first?.status == .inProgress)

        let patch: JSONValue = ["merge": true, "todos": [["id": "1", "status": "completed"]]]
        let inner: JSONValue = ["name": "todo_list", "arguments": .string(ChatJSON.stringify(patch))]
        let args: JSONValue = .string(ChatJSON.stringify(["calls": [inner]]))
        event("tool.start", ["name": "tool_call", "tool_call_id": "b", "arguments": args])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        event("tool.complete", ["name": "tool_call", "tool_call_id": "b", "arguments": args,
                                "is_error": true, "result": ["todos": done, "revision": 2]])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        event("tool.complete", ["name": "tool_call", "tool_id": "batch",
                                "args": ["calls": [inner, ["name": "read_file"]]],
                                "result": ["todos": done, "revision": 2]])
        #expect(store.activity(rid).liveTodos?.first?.status == .inProgress)
        event("tool.complete", ["name": "tool_call", "tool_id": "c", "args": args,
                                "is_error": false, "result": ["todos": done, "revision": 2]])
        #expect(store.activity(rid).retainedTodos.first?.status == .completed)
    }

    @Test func hermesPlanAdvancesAppendsRetriesAndReplaysInOneTurn() {
        store.bind(runtimeId: rid, profile: "default", storedId: "report")
        event("message.start", ["execution_generation": 7, "admission_id": "report-input"])
        store.flush()
        var readings: [String] = []
        let observation = store.observe(rid) { [store, rid] in
            guard let tasks = store.activity(rid).liveTodos else { return }
            let reading = TurnPlan.count(tasks)
            if readings.last != reading { readings.append(reading) }
        }
        defer { observation.cancel() }

        let titles = ["Read", "Compare", "Write", "Export"]
        func snapshot(_ version: Int, _ statuses: [TodoStatus]) -> JSONValue {
            let rows: [JSONValue] = statuses.enumerated().map { index, status in
                ["id": .string(String(index + 1)), "content": .string(titles[index]), "status": .string(status.rawValue)]
            }
            return ["revision": .number(Double(version)), "todos": .array(rows)]
        }
        // Hermes echoes the full saved list in tool.complete, then broadcasts todo.updated.
        func write(_ toolID: String, _ saved: JSONValue, merge: Bool = false, fail: Bool = false) {
            let rows = saved["todos"] ?? []
            let args: JSONValue = ["merge": .bool(merge), "todos": merge ? .array([rows[3] ?? .null]) : rows]
            event("tool.start", ["name": "todo_list", "tool_id": .string(toolID), "args": args])
            store.flush()
            if fail {
                event("tool.complete", ["name": "todo_list", "tool_id": .string(toolID), "args": args,
                                        "is_error": true, "result": #"{"error":"Write failed"}"#])
            } else {
                event("tool.complete", ["name": "todo_list", "tool_id": .string(toolID), "args": args,
                                        "is_error": false, "result": .string(ChatJSON.stringify(saved)),
                                        "todos": rows, "revision": saved["revision"] ?? .null])
                event("todo.updated", saved)
            }
            store.flush()
        }

        write("plan", snapshot(1, [.inProgress, .pending, .pending]))
        write("read", snapshot(2, [.completed, .inProgress, .pending]))
        write("compare", snapshot(3, [.completed, .completed, .inProgress]))
        let firstThree = snapshot(4, [.completed, .completed, .completed])
        write("write", firstThree)
        let expanded = snapshot(5, [.completed, .completed, .completed, .inProgress])
        write("append", expanded, merge: true)
        let finished = snapshot(6, [.completed, .completed, .completed, .completed])
        write("attempt", finished, merge: true, fail: true)
        #expect(TurnPlan.summary(store.activity(rid).liveTodos) == "Export")
        #expect(readings == ["0/3", "1/3", "2/3", "3/3", "3/4"])

        store.bind(runtimeId: rid, profile: "default", storedId: "report")
        store.applyResume(["session_id": .string(rid), "execution_generation": 7,
                           "running": true, "todo_state": expanded], runtimeId: rid)
        store.handle(GatewayEvent(type: "todo.updated", sessionId: rid, seq: 18, payload: firstThree,
                                  replayed: true, generation: 7))
        store.flush()
        #expect(store.activity(rid).liveTodos?.map(\.content) == titles)
        #expect(store.activity(rid).retainedTodos.last?.status == .inProgress)
        write("retry", finished, merge: true)
        event("message.complete", ["execution_generation": 7, "admission_id": "report-input", "text": "Ready"])
        store.flush()
        #expect(readings == ["0/3", "1/3", "2/3", "3/3", "3/4", "4/4"])
        #expect(store.activity(rid).retainedTodos.map(\.status) == Array(repeating: TodoStatus.completed, count: 4))
    }

    @Test func resumeTodoStateWhileIdleKeepsOnlyThePreviousList() {
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.applyResume(["session_id": .string(rid), "running": false,
                           "todo_state": ["todos": [["id": "1", "content": "A", "status": "pending"], ["id": "2", "content": "B", "status": "completed"]], "revision": 5]],
                          runtimeId: rid)
        #expect(store.activity(rid).liveTodos == nil)
        #expect(TodoRules.chipWords(store.activity(rid).retainedTodos, previous: true) == "Previous tasks 1/2")
    }

    @Test func rebindRetainsOnlyTheRightChatsLivePlanUntilExplicitIdle() {
        let next = "rebound"
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.bind(runtimeId: "other", profile: "default", storedId: "s2")
        event("todo.updated", ["todos": [["id": "1", "content": "Read", "status": "in_progress"]], "revision": 3])
        event("todo.updated", ["todos": [["id": "2", "content": "Write", "status": "pending"]], "revision": 4], sid: "other")
        store.bind(runtimeId: next, profile: "default", storedId: "s1")
        let placeholder: JSONValue = ["revision": 0, "todos": []]
        store.applyResume(["running": true, "todo_state": placeholder], runtimeId: next)
        store.applyResume(["todo_state": placeholder], runtimeId: next)
        event("todo.updated", ["todos": [], "revision": 5]) // Late frame for the old runtime.
        #expect(TurnPlan.summary(store.activity(next).liveTodos) == "Read")
        #expect(store.activity(rid).liveTodos == nil)
        store.applyResume(["running": false, "todo_state": placeholder], runtimeId: next)
        #expect(store.activity(next).liveTodos == nil)
        #expect(store.activity(next).retainedTodos.first?.content == "Read")
        event("todo.updated", ["todos": [["id": "1", "content": "Old", "status": "pending"]], "revision": 2], sid: next)
        #expect(store.activity(next).liveTodos == nil)
        #expect(TurnPlan.summary(store.activity("other").liveTodos) == "Write")
        store.applyResume(["running": false], runtimeId: "other")
        #expect(store.activity("other").liveTodos == nil)
        #expect(store.activity("other").retainedTodos.first?.content == "Write")
    }

    @Test func stopWhileReconnectingRejectsStalePlanButAcceptsTheNextTurn() {
        let session = LiveChatSession(client: client, account: client.account, profile: "default", storedSessionId: "s1", title: "Hermes",
                                      head: nil, cache: makeTempCache(), resolveSessionId: nil, frameMode: .manual)
        session.activityLink.store = store
        let snapshot: JSONValue = ["running": true, "todo_state": ["revision": 3, "todos": [
            ["id": "a", "content": "Read notes", "status": "in_progress"]]]]
        session.turn.interrupted = true
        session.activityBound(snapshot, runtimeId: rid)
        #expect(session.activity.liveTodos == nil && session.activity.retainedTodos.isEmpty)
        session.turn.interrupted = false
        session.activityFrame()
        event("todo.updated", ["todos": [["id": "b", "content": "Write report", "status": "pending"]], "revision": 4])
        #expect(TurnPlan.summary(session.activity.liveTodos) == "Write report")
        session.turn.interrupted = true
        session.activityStopPressed()
        session.activityBound(snapshot, runtimeId: "fresh")
        event("todo.updated", ["todos": [["id": "a", "content": "Delayed", "status": "pending"]]], sid: "fresh")
        #expect(session.activity.liveTodos == nil && session.activity.retainedTodos.isEmpty)
        session.turn.interrupted = false
        session.activityBound(["running": true], runtimeId: "fresh")
        event("todo.updated", ["todos": [["id": "c", "content": "New request", "status": "pending"]]], sid: "fresh")
        #expect(TurnPlan.summary(session.activity.liveTodos) == "New request")
    }

    @Test func listReadsUseStrictParamsAndReconcile() async {
        let roster = Mutex<JSONValue>(["subagents": [["subagent_id": "sa_1", "goal": "Read", "status": "running", "started_at": 100.0,
                                                       "last_tool": "read_file", "accepting_steer": true]], "delegations": []])
        client.onCall { method, _ in
            switch method {
            case "subagent.list": return roster.withLock { $0 }
            case "session.control.read": throw RPCError(code: -32601, message: "Method not found", data: nil)
            default: return .object([:])
            }
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.setVisible(runtimeId: rid, openSubagent: nil)
        #expect(await waitUntil { store.activity(rid).subagents.count == 1 })
        let list = client.calls("subagent.list").first
        #expect(list?.params == ["session_id": .string(rid), "profile": "default"])
        // A live child polls; when the roster empties, the child goes and the polls stop.
        roster.withLock { $0 = ["subagents": [], "delegations": []] }
        #expect(await waitUntil(timeout: .seconds(3)) { store.activity(rid).subagents.isEmpty })
        let calls = client.calls("subagent.list").count
        try? await Task.sleep(for: .milliseconds(400))
        #expect(client.calls("subagent.list").count == calls)
        // -32601 on control: no goal on this gateway, never read again.
        #expect(store.activity(rid).control.capability == .unsupported)
    }

    /// §16 check 12 (R:src/subagent-poll-backoff.test.ts): a roster that changes nothing doubles the wait (5 → 30 s,
    /// here 0.05 → 0.4 s); a change resets it; none at all once no child is live.
    @Test func listPollsBackOffAndStop() async {
        store.listBase = 0.05
        store.listMax = 0.4
        let roster = Mutex<JSONValue>(["subagents": [["subagent_id": "a", "goal": "g", "status": "running", "started_at": 1.0]], "delegations": []])
        client.onCall { method, _ in
            if method == "subagent.list" { return roster.withLock { $0 } }
            return .object([:])
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.setVisible(runtimeId: rid, openSubagent: nil)
        event("subagent.start", ["goal": "g", "task_count": 1, "task_index": 0, "subagent_id": "a", "status": "running"])
        try? await Task.sleep(for: .seconds(1.5))
        let steady = client.calls("subagent.list").count
        // Flat 0.05 s polling would make ~30 reads; backing off makes ~7 (hydrate, loop start, .05, .15, .35, .75, 1.15).
        #expect(steady <= 9, "reads while nothing changed: \(steady)")
        #expect(steady >= 4)
        roster.withLock { $0 = ["subagents": [["subagent_id": "a", "goal": "g", "status": "running", "started_at": 1.0, "last_tool": "terminal", "tool_count": 2],
                                               ["subagent_id": "b", "goal": "h", "status": "running", "started_at": 2.0]], "delegations": []] }
        #expect(await waitUntil(timeout: .seconds(1)) { store.activity(rid).subagents.count == 2 })
        let afterChange = client.calls("subagent.list").count
        try? await Task.sleep(for: .milliseconds(120))
        #expect(client.calls("subagent.list").count > afterChange, "back to the base rate after a change")
        roster.withLock { $0 = ["subagents": [], "delegations": []] }
        #expect(await waitUntil(timeout: .seconds(2)) { store.activity(rid).liveSubagents.isEmpty })
        let ended = client.calls("subagent.list").count
        try? await Task.sleep(for: .milliseconds(600))
        #expect(client.calls("subagent.list").count == ended, "no polls once no child is live")
    }

    @Test func staleClaimIsDroppedByDelegationStatus() async {
        client.onCall { method, params in
            if method == "delegation.status" { return ["active": [], "paused": false, "max_spawn_depth": 1, "max_concurrent_children": 3] }
            if method == "session.control.read" { throw RPCError(code: 5031, message: "busy", data: nil) }
            return .object([:])
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        event("subagent.start", ["goal": "x", "task_count": 1, "task_index": 0, "subagent_id": "sa_9", "status": "running"])
        #expect(store.hasLiveWork(profile: "default"))
        await store.staleCheck()
        #expect(!store.hasLiveWork(profile: "default"))
        #expect(client.calls("delegation.status").first?.params == ["profile": "default"])
    }

    /// [background] The shared gateway answers `agents.list` with -32601: a chat left behind still loses its claim once
    /// `subagent.roster` no longer counts its background work, and keeps it while it does.
    @Test func backgroundClaimFallsBackToTheRosterWhenAgentsListIsMissing() async {
        let busy = Mutex(true)
        client.onCall { method, _ in
            switch method {
            case "agents.list": throw RPCError(code: -32601, message: "unknown method: agents.list", data: nil)
            case "subagent.roster":
                return busy.withLock { $0 } ? ["sessions": [["session_id": "s1", "subagents": 0, "background": 1]]] : ["sessions": []]
            case "delegation.status": return ["active": []]
            default: return .object([:])
            }
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.setProcessClaims(runtimeId: rid, profile: "default", storedId: "s1", [ProcessClaim(id: "proc_1", running: true)])
        #expect(store.hasLiveWork(profile: "default"))
        #expect(store.hasLiveWork(storedId: "s1"))
        await store.staleCheck()
        #expect(client.calls("agents.list").count == 1)
        #expect(client.calls("subagent.roster").first?.params == .object([:]), "the default route asks with {}")
        #expect(store.hasLiveWork(storedId: "s1"), "still counted: kept")
        busy.withLock { $0 = false }
        await store.staleCheck()
        #expect(client.calls("agents.list").count == 1, "-32601 is remembered")
        #expect(!store.hasLiveWork(profile: "default"), "no longer counted: dropped")
        #expect(store.processClaims(runtimeId: rid).isEmpty)
    }

    /// [background] The chat on screen keeps its claims: its own `process.list` poll is the authority there.
    @Test func backgroundClaimOfTheChatOnScreenIsLeftToItsOwnPoll() async {
        client.onCall { method, _ in
            switch method {
            case "agents.list": throw RPCError(code: -32601, message: "unknown method: agents.list", data: nil)
            case "subagent.roster": return ["sessions": []]
            default: return .object([:])
            }
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        store.setVisible(runtimeId: rid, openSubagent: nil)
        store.setProcessClaims(runtimeId: rid, profile: "default", storedId: "s1", [ProcessClaim(id: "proc_1", running: true)])
        await store.staleCheck()
        #expect(store.hasLiveWork(storedId: "s1"))
        #expect(client.calls("subagent.roster").isEmpty, "nothing to ask for")
    }

    @Test func goalReadAndActions() async throws {
        let snapshot = ControlRulesTests.snapshot(ControlRulesTests.goal)
        client.onCall { method, params in
            switch method {
            case "session.control.read": return ["control": snapshot]
            case "session.control":
                var goal = ControlRulesTests.goal.object!
                goal["status"] = "paused"
                return ["control": ControlRulesTests.snapshot(.object(goal)),
                        "dispatch": ["type": "exec", "output": "⏸ Goal paused", "notice": nil, "message": nil, "display": nil]]
            default: return .object([:])
            }
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        #expect(await waitUntil { store.activity(rid).goal != nil })
        let dispatch = try await store.runControl(runtimeId: rid, action: "goal.pause", args: [:])
        #expect(dispatch.type == "exec")
        #expect(store.activity(rid).goal?.status == .paused)
        #expect(client.calls("session.control").first?.params == ["session_id": .string(rid), "profile": "default", "action": "goal.pause", "args": [:]])
        // An update event replaces it; a malformed one is ignored.
        event("session.control.update", ["control": snapshot])
        #expect(store.activity(rid).goal?.status == .active)
        event("session.control.update", ["control": ["goal": "nope"]])
        #expect(store.activity(rid).goal?.status == .active)
    }

    @Test func steerAndStopAnswers() async {
        client.onCall { method, params in
            switch method {
            case "subagent.steer": return ["status": "queued", "subagent_id": params["subagent_id"] ?? nil, "text": params["text"] ?? nil]
            case "subagent.interrupt": return ["found": false, "subagent_id": params["subagent_id"] ?? nil]
            default: return .object([:])
            }
        }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        #expect(await store.steer(runtimeId: rid, subagentId: "sa_1", text: "  Only open issues ") == .queued)
        #expect(client.calls("subagent.steer").first?.params["text"] == "Only open issues")
        #expect(await store.steer(runtimeId: rid, subagentId: "sa_1", text: "   ") == .rejected)
        #expect(client.calls("subagent.steer").count == 1)
        #expect(await store.interrupt(runtimeId: rid, subagentId: "sa_1") == false)
    }

    @Test func liveWorkStepsTrackHelpersAndBackgroundCommands() {
        var summaryChanges = 0
        store.onLiveSummaryChange = { summaryChanges += 1 }
        store.bind(runtimeId: rid, profile: "default", storedId: "s1")
        #expect(store.liveWorkSteps().isEmpty)
        event("subagent.start", ["goal": "Check fixtures", "task_count": 1, "task_index": 0, "subagent_id": "sa_1", "status": "running"])
        #expect(summaryChanges == 1)
        #expect(store.liveWorkSteps().map { "\($0.profile)|\($0.storedId ?? "")|\($0.phrase)" } == ["default|s1|1 helper working"])
        event("subagent.start", ["goal": "Check more fixtures", "task_count": 2, "task_index": 1, "subagent_id": "sa_2", "status": "queued"])
        #expect(summaryChanges == 2, "count increase notifies even when liveProfiles did not change")
        #expect(store.liveWorkSteps().first?.phrase == "2 helpers working")
        store.setProcessClaims(runtimeId: rid, profile: "default", storedId: "s1", [ProcessClaim(id: "proc_1", running: true)])
        #expect(summaryChanges == 3)
        #expect(store.liveWorkSteps().first?.phrase == "2 helpers working · 1 background task")
        store.setProcessClaims(runtimeId: rid, profile: "default", storedId: "s1", [])
        store.stopped(runtimeId: rid)
        #expect(store.liveWorkSteps().isEmpty)
    }
}

#if DEBUG && !targetEnvironment(macCatalyst)
import UIKit

@MainActor @Suite("Activity · isolated todo replay", .serialized)
struct TodoReplayTests {
    private final class ShelfSession: FakeChatSession, ChatActivityProviding {
        var activity = ChatActivity()
        var onActivityChange: (() -> Void)?
        let liveStep: ToolLine? = nil
        let statusIsWorking = false
        let providerWait: String? = nil
        let displayFlags = DisplayFlags()
        let activityStore: ActivityStore? = nil
        let activityRuntimeId: String? = nil
        let hiddenTurnAnchor: String? = nil
        var revealedSteps: Set<String> = []
        func sendHidden(_ text: String, display: String?) {}
        func reasoningSeconds(messageId: String) -> [Int: Double] { [:] }
        func setActivityVisible(_ visible: Bool, openSubagent: String?) {}
    }

    private let store = ActivityStore(client: FakeGatewayClient(), frameMode: .manual)
    private let a = "aa000001", rebound = "aa000002", b = "bb000001"
    private let partial: [TodoStatus] = [.completed, .completed, .inProgress, .pending]
    private let done = Array(repeating: TodoStatus.completed, count: 4)

    init() {
        store.now = { 100 }
        store.bind(runtimeId: a, profile: "demo", storedId: "fixture-A")
    }

    private func snapshot(_ revision: Int, _ states: [TodoStatus], plan: String = "P") -> JSONValue {
        let titles = ["Collect", "Sort", "Verify result", "Export"]
        let rows: [JSONValue] = states.enumerated().map { index, status in
            ["id": .string("\(plan)-\(index)"), "content": .string(titles[index]), "status": .string(status.rawValue)]
        }
        return ["revision": .number(Double(revision)), "todos": .array(rows)]
    }

    private func send(_ type: String, _ payload: JSONValue = [:], to id: String? = nil) {
        store.handle(GatewayEvent(type: type, sessionId: id ?? a, seq: nil, payload: payload))
    }

    private func resume(_ state: JSONValue?, on id: String) {
        var reply: [String: JSONValue] = ["running": false, "session_id": .string(id)]
        reply["todo_state"] = state
        store.applyResume(.object(reply), runtimeId: id)
    }

    // Project the actual store snapshot into a fresh, idle controller. No hidden cards or other work.
    private func check(_ label: String, _ states: [TodoStatus], on id: String? = nil,
                       plan: String = "P", card: ShelfPieceKind? = nil) {
        store.flush()
        let session = ShelfSession(count: 0, title: id ?? a)
        let state = store.activity(id ?? a)
        session.activity = state
        let chat = ChatViewController(session: session)
        chat.loadViewIfNeeded()
        chat.activity.updateShelf(animated: false)
        let entries = chat.activity.shelf.summary.entries.filter { $0.kind == .previousTasks || $0.kind == .tasks }
        let ids = state.retainedTodos.map(\.id)
        let statuses = state.retainedTodos.map(\.status)
        print("TODO-REPLAY \(label) rid=\(id ?? a) ids=\(ids) retained=\(statuses.map(\.rawValue)) live=\(state.liveTodos?.count ?? 0) cards=\(entries.map { "\($0.kind):\($0.words)" })")
        #expect(ids == states.indices.map { "\(plan)-\($0)" })
        #expect(statuses == states)
        #expect(entries.map(\.kind) == [card].compactMap { $0 })
        if let card {
            let count = "\(states.filter { $0 == .completed }.count)/\(states.count)"
            #expect(entries.first?.words.hasSuffix(count) == true)
            if card == .previousTasks { #expect(state.liveTodos == nil) }
            else { #expect(state.liveTodos == state.retainedTodos) }
        }
    }

    private func start() {
        send("message.start")
        send("todo.updated", snapshot(47, partial))
        check("P47", partial, card: .tasks)
    }

    @Test func finalAndLateOlderSnapshot() {
        start()
        send("todo.updated", snapshot(48, done))
        #expect(store.activity(a).liveTodos?.map(\.status) == done)
        send("todo.updated", snapshot(47, partial)) // No transport sequence: exercise the revision guard.
        send("message.complete")
        send("message.start") // clear linger, not the watermark
        send("message.complete")
        check("48 then late 47", done)
    }

    @Test func missedFinalRebindAndRecover() {
        start() // P48 archived off-device, never sent here
        store.bind(runtimeId: rebound, profile: "demo", storedId: "fixture-A")
        resume(nil, on: rebound)
        check("reconnect missing snapshot", partial, on: rebound, card: .previousTasks)
        resume(snapshot(48, done), on: rebound)
        check("resume 48", done, on: rebound)
        resume(snapshot(47, partial), on: rebound)
        check("late restore 47", done, on: rebound)
    }

    @Test func retainedAcrossTurnAndContextRestore() {
        start()
        send("message.complete")
        send("message.start")
        send("message.complete")
        check("next idle turn", partial, card: .previousTasks)
        resume(snapshot(48, done), on: a)
        check("activate 48", done)
    }

    @Test func openPanelReconcilesOnlyTheDisplayedPlan() throws {
        start()
        send("message.complete")
        let session = ShelfSession(count: 0, title: a)
        session.activity = store.activity(a)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let chat = ChatViewController(session: session)
        window.rootViewController = chat
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func refresh() {
            store.flush()
            session.activity = store.activity(a)
            chat.activity.updateShelf(animated: false)
            window.layoutIfNeeded()
        }
        refresh()
        guard chat.traitCollection.userInterfaceIdiom == .phone else { return }
        UIView.performWithoutAnimation { chat.activity.shelf.onToggle?() }
        let page = try #require(chat.presentedViewController as? WorkProgressPage)
        func labels() -> [String] {
            page.view.layoutIfNeeded()
            func texts(_ view: UIView) -> [String] {
                guard !view.isHidden else { return [] }
                if let label = view as? UILabel, let text = label.text { return [text] }
                return view.subviews.flatMap { texts($0) }
            }
            return texts(page.view)
        }
        let unknown = String(localized: "Result unconfirmed")
        let complete = String(localized: "Completed") + " 4/4"
        #expect(labels().contains(unknown))
        send("todo.updated", snapshot(48, done))
        refresh()
        #expect(labels().contains(complete))
        #expect(!labels().contains(unknown))
        #expect(!labels().contains(String(localized: "Previous tasks")))
        check("re-enter after panel completion", done)
        #expect(!chat.activity.shelf.showsWorkCapsule)
        page.render(items: [], retained: session.activity.retainedTodos, previous: false, paused: false,
                    offline: false, children: [], colors: [:], jobs: 1)
        #expect(labels().contains(String(localized: "Background Tasks") + " · 1"))
        #expect(!labels().contains(complete))
        refresh()
        #expect(labels().contains(unknown))
        send("message.start")
        send("todo.updated", snapshot(49, partial, plan: "Q"))
        send("message.complete")
        refresh()
        #expect(labels().contains(String(localized: "Completed") + " 2/4"))
        #expect(!labels().contains(complete))
        resume(snapshot(50, done, plan: "R"), on: a)
        refresh()
        #expect(labels().contains(unknown))
        #expect(!labels().contains(complete))
    }

    @Test func finalDeliveredAfterTurnEnd() {
        start()
        send("message.complete")
        send("todo.updated", snapshot(48, done))
        check("late final 48", done)
        #expect(store.activity(a).liveTodos == nil)
        send("todo.updated", snapshot(49, partial))
        resume(snapshot(47, partial), on: a)
        check("no resurrection", done)
    }

    @Test func sequencedFinalMustMatchEndedTurn() {
        func frame(_ type: String, _ seq: Int, _ payload: JSONValue, generation: Int = 7, admission: String = "turn") {
            guard case .object(var fields) = payload else { Issue.record("Expected snapshot object"); return }
            fields["execution_generation"] = .number(Double(generation))
            fields["admission_id"] = .string(admission)
            store.handle(GatewayEvent(type: type, sessionId: a, seq: seq, payload: .object(fields)))
        }
        frame("message.start", 1, [:])
        frame("todo.updated", 2, snapshot(47, partial))
        frame("message.complete", 3, [:])
        frame("todo.updated", 3, snapshot(48, done))
        frame("todo.updated", 4, snapshot(48, done), generation: 6)
        frame("todo.updated", 5, snapshot(48, done), admission: "other")
        check("stale or foreign", partial, card: .previousTasks)
        frame("todo.updated", 6, snapshot(48, done))
        check("current", done)
        #expect(store.activity(a).liveTodos == nil)
    }

    @Test func lateFinalCannotReplaceDifferentPlan() {
        start()
        send("message.complete")
        send("todo.updated", snapshot(48, done, plan: "Q"))
        check("different ids", partial, card: .previousTasks)
        send("todo.updated", snapshot(48, done))
        check("conflicting successor", partial, card: .previousTasks)
    }

    @Test func lateFinalCannotCrossRebind() {
        start()
        send("message.complete")
        store.bind(runtimeId: rebound, profile: "demo", storedId: "fixture-A")
        send("todo.updated", snapshot(48, done), to: rebound)
        check("new binding", partial, on: rebound, card: .previousTasks)
    }

    @Test(arguments: ["error", "cancelled", "reconnect", "next turn", "changed content", "partial", "gap"])
    func noCompletionByInference(_ scenario: String) {
        start()
        if scenario == "error" { send("error") }
        else { send("message.complete", scenario == "cancelled" ? ["outcome": "cancelled"] : [:]) }
        var final = snapshot(48, done)
        switch scenario {
        case "reconnect": send("gateway.ready", to: "")
        case "next turn": send("message.start"); send("message.complete")
        case "changed content":
            var rows = final["todos"]?.array ?? []
            rows[0] = ["id": "P-0", "content": "Other", "status": "completed"]
            final = ["revision": 48, "todos": .array(rows)]
        case "partial": final = snapshot(48, [.completed, .completed, .completed, .pending])
        case "gap": final = snapshot(99, done)
        default: break
        }
        send("todo.updated", final)
        check(scenario, partial, card: .previousTasks)
    }

    @Test func nextPlanAndOtherChat() {
        start()
        send("todo.updated", snapshot(48, done))
        send("message.complete")
        send("message.start")
        send("todo.updated", snapshot(49, partial, plan: "Q"))
        send("todo.updated", snapshot(48, done))
        check("new Q49 after late P48", partial, plan: "Q", card: .tasks)
        store.bind(runtimeId: b, profile: "demo", storedId: "fixture-B")
        resume(snapshot(1, partial), on: b)
        check("switch B same P IDs", partial, on: b, card: .previousTasks)
        check("return A", partial, plan: "Q", card: .tasks)
    }

    // Sequence ownership is a fixture assumption, not a field in todo_state.
    // A replay epoch is only a transport signal; it does not prove a new todo sequence.
    @Test(arguments: [false, true]) func archiveAndRewrite(rebind: Bool) {
        send("gateway.ready", ["replay_epoch": "one"], to: "")
        start()
        send("message.complete")
        let id = rebind ? rebound : a
        if rebind {
            send("gateway.ready", ["replay_epoch": "two"], to: "")
            store.bind(runtimeId: id, profile: "demo", storedId: "fixture-A")
        }
        // Archive P48 was not delivered. Empty r0 alone cannot establish completion.
        resume(snapshot(0, []), on: id)
        check("empty 0", partial, on: id, card: .previousTasks)
        send("message.start", to: id)
        send("todo.updated", snapshot(1, done), to: id)
        send("message.complete", to: id)
        // Diagnostic baseline: both inputs currently retain P47. A lower number alone is ambiguous.
        check("rewrite 1", partial, on: id, card: .previousTasks)
        resume(snapshot(48, done), on: id)
        check("archive 48 delivered", done, on: id)
        resume(snapshot(0, []), on: id)
        resume(snapshot(1, done), on: id)
        check("known 48 then 0 then 1", done, on: id)
    }

    @Test func independentSequenceWithoutInheritedWatermark() {
        start()
        resume(snapshot(48, done), on: a)
        store.unbind(runtimeId: a)
        store.bind(runtimeId: rebound, profile: "demo", storedId: "fixture-A")
        resume(snapshot(0, []), on: rebound)
        check("fresh empty 0", [], on: rebound)
        resume(snapshot(1, done), on: rebound)
        check("fresh rewrite 1", done, on: rebound)
    }
}
#endif

@MainActor
@Suite("Activity · reasoning timing")
struct ReasoningTimingTests {
    @Test func thoughtForSecondsThenBrieflyThenHistory() throws {
        let client = FakeGatewayClient()
        let session = LiveChatSession(client: client, account: client.account, profile: "default", storedSessionId: "s1", title: "Hermes",
                                      head: nil, cache: makeTempCache(), resolveSessionId: nil, frameMode: .manual)
        var now = Date(timeIntervalSince1970: 1000)
        session.activityLink.clock = { now }
        session.messages = [ChatMessage(id: "m1", role: .assistant, parts: [.reasoning("thinking")], timestamp: nil, rowId: nil, isStreaming: true)]
        session.rebuildIndex()
        session.turn.streamId = "m1"
        session.noteReasoningTimes()
        now = now.addingTimeInterval(7.4)
        session.messages[0].parts.append(.tool(ToolCall(id: "t", name: "terminal", title: "t", argsText: nil, summary: nil, state: .running, durationSeconds: nil)))
        session.noteReasoningTimes()
        #expect(session.reasoningSeconds(messageId: "m1") == [0: 7])
        // A second, brief thought.
        session.messages[0].parts.append(.reasoning("more"))
        session.noteReasoningTimes()
        now = now.addingTimeInterval(0.4)
        session.messages[0].isStreaming = false
        session.noteReasoningTimes()
        #expect(session.reasoningSeconds(messageId: "m1")[2] == 0)
        #expect(session.reasoningSeconds(messageId: "history").isEmpty)
    }
}
