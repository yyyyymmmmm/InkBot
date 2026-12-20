import Foundation
import Testing
@testable import InkBot

@MainActor
struct AIInboxTests {
    @Test func liveApprovalIsReadOnlyDeduplicatedAndRemovedOnCancel() async throws {
        let client = FakeGatewayClient()
        let inbox = AIInbox(client: client, defaults: nil)
        let center = ServerRequestCenter(client: client, autoStart: false, enabled: true)
        let link = PromptChatLink(center: center)
        link.bind(runtime: "runtime", profile: "north", profileParam: "north", storedId: "stored")
        let event = GatewayEvent(type: LocalEvent.serverRequest, sessionId: "runtime", seq: nil, payload: [
            "id": "request", "method": "approval", "replayed": false, "epoch": 1,
            "params": ["session_id": "runtime", "command": "example", "description": "Review report"]
        ])
        center.receive(event)
        center.receive(event)
        inbox.updateApprovals(from: center)
        #expect(inbox.needsActionCount == 1)
        let row = try #require(inbox.items.first)
        #expect(row.storedSessionId == "stored")
        #expect(CronInboxView.Filter.approvals.includes(row))
        #expect(!CronInboxView.Filter.scheduled.includes(row))
        #expect(row.profile == "north")
        await inbox.setRead(row, read: true)
        inbox.updateApprovals(from: center)
        #expect(inbox.unreadCount == 0)
        #expect(inbox.needsActionCount == 1)
        #expect(center.entry("request")?.state == .open)
        #expect(client.calls.isEmpty)
        center.receive(GatewayEvent(type: "request.cancel", sessionId: "runtime", seq: nil,
                                    payload: ["id": "request", "method": "approval", "reason": "timeout"]))
        inbox.updateApprovals(from: center)
        #expect(inbox.items.isEmpty)
    }

    @Test func scopedArchiveAndActionSurviveReload() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeGatewayClient()
        client.onCall { _, _ in
            let row: JSONValue = ["session_id": "run", "preview": "Report", "unread": true]
            return ["items": .array([row, row])]
        }
        func load(_ gateway: FakeGatewayClient) async -> AIInbox {
            let inbox = AIInbox(client: gateway, defaults: defaults)
            await inbox.refresh(profile: "north")
            await inbox.refresh(profile: "south")
            return inbox
        }
        let first = await load(client)
        #expect(first.unreadCount == 2)
        let north = try #require(first.items.first { $0.profile == "north" })
        first.toggleAction(north)
        first.toggleArchive(north)
        let again = await load(client)
        #expect(again.unreadCount == 1)
        #expect(again.needsActionCount == 0)
        let archivedItem = again.items.first(where: \.archived)
        let archived = try #require(archivedItem)
        #expect(archived.profile == "north")
        #expect(CronInboxView.Filter.archived.includes(archived))
        #expect(!CronInboxView.Filter.action.includes(archived))
        #expect(!CronInboxView.Filter.unread.includes(archived))
        again.toggleArchive(archived)
        #expect(again.needsActionCount == 1)
        let other = FakeGatewayClient(account: GatewayAccount(id: "other", baseURL: client.account.baseURL,
                                                              kind: .password, username: "fixture", label: "Demo"))
        other.onCall { _, _ in ["items": [["session_id": "run", "unread": true]]] }
        let isolated = await load(other)
        #expect(isolated.needsActionCount == 0)
        #expect(isolated.unreadCount == 2)
    }

    @Test func failedReadRollsBackAndRetriesInOwningProfile() async throws {
        let client = FakeGatewayClient()
        client.onCall { method, _ in
            if method == "inbox.read" { throw URLError(.notConnectedToInternet) }
            return ["items": [["session_id": "run", "unread": true]]]
        }
        let inbox = AIInbox(client: client, defaults: nil)
        await inbox.refresh(profile: "north")
        let row = try #require(inbox.items.first)
        await inbox.setRead(row, read: true)
        #expect(inbox.unreadCount == 1)
        #expect(inbox.failedReads[row.id] == true)
        client.onCall { _, _ in ["unread": false] }
        await inbox.retryReads()
        #expect(inbox.unreadCount == 0)
        #expect(inbox.failedReads.isEmpty)
        #expect(client.calls("inbox.read").last?.params["profile"]?.string == "north")
    }

    @Test func resultExcludesToolsHiddenTextAndFollowUps() async throws {
        let client = FakeGatewayClient()
        let run = CronInboxItem(sessionId: "run", jobId: "job", jobName: "Report", deliveredAt: 5,
                                preview: "Preview", unread: true, running: false, profile: "north")
        client.onRest { _, _ in
            Data(#"{"session_id":"run","profile":"north","messages":[{"role":"user","content":"task"},{"role":"assistant","content":"working","tool_calls":[{}]},{"role":"tool","content":"data"},{"role":"assistant","content":[{"type":"thinking","text":"internal"},{"type":"text","text":"Result"}]},{"role":"assistant","hidden":true,"content":"hidden"},{"role":"user","content":"follow-up"},{"role":"assistant","content":"another answer"}]}"#.utf8)
        }
        let inbox = AIInbox(client: client, defaults: nil)
        let result = try await inbox.result(for: run)
        #expect(result == "Result")
        #expect(client.restLog.first?.query.contains(URLQueryItem(name: "profile", value: "north")) == true)
        client.onRest { _, _ in Data(#"{"profile":"south","messages":[{"role":"assistant","content":"other"}]}"#.utf8) }
        let mismatched = try await inbox.result(for: run)
        #expect(mismatched == nil)
        client.onRest { _, _ in Data(#"{"messages":[]}"#.utf8) }
        let empty = try await inbox.result(for: run)
        #expect(empty == nil)
        #expect(client.calls.isEmpty)
    }
}