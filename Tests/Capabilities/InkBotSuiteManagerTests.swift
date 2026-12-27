import Foundation
import Testing
@testable import InkBot

@MainActor @Suite struct InkBotSuiteManagerTests {
    private let tag = "inkbot-plugins-v1.2.3"
    private let commit = String(repeating: "b", count: 40)
    private func manager(_ client: FakeGatewayClient) -> InkBotSuiteManager {
        let release = InkBotReleaseFeed.Snapshot(versions: Dictionary(uniqueKeysWithValues:
            InkBotPluginDeployment.ids.map { ($0, "1.2.3") }), commit: commit, tag: tag)
        return InkBotSuiteManager(client: client, profile: "default", releaseFeed: { release })
    }

    @Test func busyDoesNotWriteUnlessExplicitlyScheduled() async throws {
        let client = FakeGatewayClient()
        let id = commit
        client.onRest { path, _ in
            if path.hasSuffix("/status") {
                return try (["supported": true, "state": "idle", "busy": true] as JSONValue).encoded()
            }
            if path.hasSuffix("/cancel") {
                return try (["supported": true, "state": "idle"] as JSONValue).encoded()
            }
            return try (["supported": true, "state": "queued", "target": "1.2.3", "commit": .string(id)] as JSONValue).encoded()
        }
        let api = manager(client)
        do { _ = try await api.install(tag: tag, whenIdle: false); Issue.record("Busy update accepted") }
        catch InkBotSuiteManager.Failure.busy {}
        #expect(client.restLog.count == 1)
        let queued = try await api.install(tag: tag, whenIdle: true)
        #expect(queued.phase == "queued")
        let cancelled = try await api.cancel(queued)
        #expect(cancelled.phase == "idle")
        #expect(client.restLog.map { $0.path }.suffix(2) == ["/api/plugins/inkbot-bridge/suite/update", "/api/plugins/inkbot-bridge/suite/cancel"])
    }

    @Test func staleReleaseAndUnverifiedScopeNeverWrite() async throws {
        let client = FakeGatewayClient()
        client.onRest { _, _ in try (["supported": true, "state": "idle"] as JSONValue).encoded() }
        let restricted = InkBotSuiteManager(client: client, profile: "another")
        let status = try await restricted.status()
        #expect(!status.available && client.restLog.isEmpty)
        do { _ = try await manager(client).install(tag: "inkbot-plugins-v1.2.2", whenIdle: true); Issue.record("Accepted stale version") }
        catch InkBotSuiteManager.Failure.changed {}
        #expect(client.restLog.count == 1)
    }

    @Test func unverifiedInstallNeverClaimsCompletion() throws {
        let next = try InkBotSuiteManager.Status.decode(["supported": true, "state": "pendingRestart"])
        #expect(next.phase == "restart")
        let failed = try InkBotSuiteManager.Status.decode(["supported": true, "state": "failed", "reason": "private diagnostic"])
        #expect(failed.message?.contains("private diagnostic") == false)
        #expect(throws: InkBotSuiteManager.Failure.self) {
            try InkBotSuiteManager.Status.decode(["supported": true, "state": "unknown"])
        }
    }
}
