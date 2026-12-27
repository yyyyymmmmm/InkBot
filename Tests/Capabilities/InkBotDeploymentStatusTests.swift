import Foundation
import Testing
@testable import InkBot

@Suite struct InkBotDeploymentStatusTests {
    @Test func writeReceiptAndReadBackAreIndependent() {
        #expect(InkBotDeploymentReceipt(acknowledged: false, readBackMatches: false) == .unknown)
        #expect(InkBotDeploymentReceipt(acknowledged: false, readBackMatches: true) == .unknown)
        #expect(InkBotDeploymentReceipt(acknowledged: true, readBackMatches: false) == .written)
        #expect(InkBotDeploymentReceipt(acknowledged: true, readBackMatches: true) == .verified)
    }

    @Test func explicitRefusalIsNotAnUnknownReceipt() {
        #expect(InkBotPluginDeployment.isDefiniteFailure(RPCError(code: 4021, message: "refused")))
        #expect(!InkBotPluginDeployment.isDefiniteFailure(URLError(.timedOut)))
        #expect(!InkBotPluginDeployment.isDefiniteFailure(CancellationError()))
        #expect(InkBotDeploymentReceipt(acknowledged: false, readBackMatches: false, rejected: true) == .failed)
        #expect(InkBotDeploymentReceipt(acknowledged: true, readBackMatches: false, rejected: true) == .written)
    }

    @Test func confirmationAndHistoryAreScoped() {
        let firstStore = NSObject(), secondStore = NSObject()
        let store = ObjectIdentifier(firstStore)
        let original = InkBotDeploymentScope(accountID: "demo", profileID: "study", storeID: store)
        #expect(original == InkBotDeploymentScope(accountID: "demo", profileID: "study", storeID: store))
        #expect(original != InkBotDeploymentScope(accountID: "alternate", profileID: "study", storeID: store))
        #expect(original != InkBotDeploymentScope(accountID: "demo", profileID: "work", storeID: store))
        #expect(original != InkBotDeploymentScope(accountID: "demo", profileID: "study", storeID: ObjectIdentifier(secondStore)))
        let history = InkBotDeploymentScope.historyKey(accountID: "demo", profileID: "study")
        #expect(history == InkBotDeploymentScope.historyKey(accountID: "demo", profileID: "study"))
        #expect(history.hasPrefix("inkbot.deployment."))
        #expect(history != InkBotDeploymentScope.historyKey(accountID: "demos", profileID: "tudy"))
        #expect(history != InkBotDeploymentScope.historyKey(accountID: "demo", profileID: "work"))
        #expect(history != InkBotDeploymentScope.historyKey(accountID: nil, profileID: "study"))
    }
}

extension InkBotDeploymentStatusTests {
    @Test func profilePermissionsAndScreenCompatibilityUseSeparateSignals() {
        func read(_ extras: [String: JSONValue]) -> InkBotServiceState {
            let base: [String: JSONValue] = ["ok": true, "plugin": "inkbot-screen", "installed": true, "enabled": true]
            return .read(id: "inkbot-screen", installed: "2.0.0", response: .object(base.merging(extras) { _, b in b }))
        }
        #expect(read(["installed": false, "enabled": false, "drift": ["sample"]]) == .incompatible)
        #expect(read(["installed": false, "drift": []]) == .unavailable)
        #expect(read(["platform": "linux", "installed": false]) == .unsupported)
        #expect(read(["enabled": false]) == .off)
        #expect(read(["state": "needs_setup"]) == .needsSetup)
        #expect(read(["state": "needs_permission"]) == .needsPermission)
        #expect(read(["helper": ["tcc": ["screen": false]]]) == .needsPermission)
        #expect(read(["profileAllowed": false]) == .restricted)
        #expect(read(["state": "paused"]) == .paused)
        #expect(read(["blocker": "Unrecognized condition"]) == .unavailable)
        #expect(read(["version": "1.0.0", "state": "ready"]) == .pendingActivation)
        #expect(read(["version": "2.0.0", "state": "ready"]) == .ready)
        #expect(read(["ok": false]) == .unavailable)
    }

    @Test func loadedCodeAndReminderPreferenceAreIndependent() {
        func read(_ extras: [String: JSONValue]) -> InkBotServiceState {
            let base: [String: JSONValue] = [
                "plugin": "inkbot-proactive", "installedVersion": "2.0.0", "version": "2.0.0", "enabled": false
            ]
            return .read(id: "inkbot-proactive", installed: "2.0.0", response: .object(base.merging(extras) { _, b in b }))
        }
        #expect(read(["activation": "current"]) == .off)
        #expect(read(["activation": "current", "enabled": true]) == .ready)
        #expect(read(["activation": "pending"]) == .pendingActivation)
        #expect(read(["version": "1.0.0"]) == .pendingActivation)
        #expect(read(["activation": "unknown"]) == .unavailable)
        #expect(read(["activation": "current", "installedVersion": "1.0.0"]) == .unavailable)
        #expect(read(["plugin": "inkbot-bridge"]) == .unavailable)
    }

    @Test func idleSessionsAreSafeButActiveOrUncertainSessionsBlockChanges() {
        #expect(InkBotPluginDeployment.safeToChange(["sessions": []]))
        #expect(InkBotPluginDeployment.safeToChange(["sessions": [["status": "idle"]]]))
        #expect(!InkBotPluginDeployment.safeToChange(["sessions": [["status": "idle", "busy": true]]]))
        #expect(!InkBotPluginDeployment.safeToChange(["sessions": [["status": "idle", "running": true]]]))
        #expect(!InkBotPluginDeployment.safeToChange([:]))
        for status in ["queued", "working", "waiting", "busy", "starting", "running", "unknown"] {
            let snapshot: JSONValue = ["sessions": [["status": "idle"], ["status": .string(status)]]]
            #expect(!InkBotPluginDeployment.safeToChange(snapshot))
        }
    }

    @MainActor @Test func suiteUsesOnlyOneAlignedVersionAndKeepsHealthSeparate() async throws {
        let client = BotsFakeGatewayClient()
        let ids = InkBotPluginNames.ids
        let versions = Dictionary(uniqueKeysWithValues: ids.map { ($0, "2.0.0") })
        let release = InkBotReleaseFeed.Snapshot(versions: versions, commit: String(repeating: "a", count: 40),
                                                tag: "inkbot-plugins-v2.0.0")
        let deployment = InkBotPluginDeployment(client: client, profile: "otto", releaseFeed: { _ in release })
        client.on("plugins.manage") { _ in
            ["plugins": .array(ids.map { ["name": .string($0), "version": "1.0.0", "status": "enabled"] })]
        }
        client.onREST { _, path, _, _ in
            switch path {
            case "/api/plugins/inkbot-proactive/status":
                return Data(#"{"plugin":"inkbot-proactive","version":"1.0.0","enabled":false}"#.utf8)
            case "/api/plugins/inkbot-screen/health":
                return Data(#"{"ok":true,"plugin":"inkbot-screen","installed":false,"drift":["example"]}"#.utf8)
            default: throw URLError(.notConnectedToInternet)
            }
        }
        let items = try await deployment.check()
        let suite = InkBotSuiteStatus(plugins: items)
        #expect(suite.installedVersion == "1.0.0")
        #expect(suite.availableVersion == "2.0.0")
        #expect(suite.releaseKnown)
        #expect(items.first { $0.id == "inkbot-proactive" }?.service == .off)
        #expect(items.first { $0.id == "inkbot-screen" }?.service == .incompatible)
        let call = try #require(client.restCalls.first { $0.path == "/api/plugins/inkbot-proactive/status" })
        #expect(call.query.contains(URLQueryItem(name: "health", value: "true")))
        #expect(call.query.contains(URLQueryItem(name: "profile", value: "otto")))
        #expect(InkBotSuiteStatus(plugins: Array(items.dropLast())).installedVersion == nil)
        client.on("plugins.manage") { _ in
            ["plugins": .array(ids.map { id in
                ["name": .string(id), "version": .string(id == "inkbot-bridge" ? "3.0.0" : "1.0.0"), "status": "enabled"]
            })]
        }
        let mixed = InkBotSuiteStatus(plugins: try await deployment.check())
        #expect(!mixed.isCurrent)
        #expect(mixed.installedVersion == nil)
        #expect(mixed.availableVersion == nil)
    }
}
