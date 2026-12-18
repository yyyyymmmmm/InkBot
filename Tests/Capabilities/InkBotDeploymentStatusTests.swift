import Foundation
import Testing
@testable import InkBot

@Suite struct InkBotDeploymentStatusTests {
    private let ids: Set<String> = ["bridge", "browser", "reminders", "screen"]

    private func status(connected: Bool = true, writable: Bool = true, checked: Bool = true, busy: Bool = false,
                        plugins: Bool = true, catalog: Bool = true, verified: Set<String>? = nil,
                        changes: Int = 0, blocked: Bool = false, known: Bool = true) -> InkBotDeploymentStatus {
        InkBotDeploymentStatus(connected: connected, writeAllowed: writable, checked: checked, busy: busy,
                               pluginInventoryOK: plugins, catalogOK: catalog, expectedPlugins: ids,
                               verifiedPlugins: verified ?? ids, changes: changes, actionBlocked: blocked, knownFeatures: known)
    }

    @Test func incompleteReadWinsOverGreenAndCount() {
        #expect(status(catalog: false) == .needsCheck(hasKnownFeatures: true))
        #expect(status(catalog: false, changes: 4) == .needsCheck(hasKnownFeatures: true))
        #expect(status(plugins: false, verified: [], known: false) == .needsCheck(hasKnownFeatures: false))
        #expect(status(blocked: true) == .needsCheck(hasKnownFeatures: true))
        #expect(status(checked: false) == .needsCheck(hasKnownFeatures: false))
    }

    @Test func pendingAlwaysOffersReadOnlyRecheckBeforeActionablePluginsOrSkills() {
        let allPending = status(verified: [], changes: 3, blocked: true, known: false)
        let partlyKnown = status(catalog: false, changes: 4)
        #expect(allPending == .needsCheck(hasKnownFeatures: false))
        #expect(partlyKnown == .needsCheck(hasKnownFeatures: true))
        #expect(allPending.primaryAction(pluginChanges: 0, hasSkills: true) == .recheck)
        #expect(partlyKnown.primaryAction(pluginChanges: 3, hasSkills: true) == .recheck)
        #expect(status(checked: false).primaryAction(pluginChanges: 3, hasSkills: true) == .recheck)
        #expect(status(connected: false).primaryAction(pluginChanges: 0, hasSkills: false) == .recheck)
    }

    @Test func knownStatusesKeepTheirSinglePrimaryAction() {
        #expect(status(changes: 3).primaryAction(pluginChanges: 2, hasSkills: true) == .reviewPlugins(2))
        #expect(status(changes: 1).primaryAction(pluginChanges: 0, hasSkills: true) == .reviewSkills)
        #expect(status().primaryAction(pluginChanges: 0, hasSkills: false) == .checkUpdates)
        #expect(status(busy: true).primaryAction(pluginChanges: 1, hasSkills: true) == .progress)
        #expect(status(writable: false).primaryAction(pluginChanges: 1, hasSkills: true) == .none)
    }

    @Test func knownResultsOnly() {
        #expect(status() == .ready)
        #expect(status(changes: 2) == .changes(2))
        #expect(status(verified: ["bridge", "other", "reminders", "screen"]) == .noChanges)
        #expect(status(writable: false, changes: 2) == .readOnly)
        #expect(status(connected: false) == .disconnected)
        #expect(status(busy: true) == .checking)
    }

    @Test func writeReceiptAndReadBackAreIndependent() {
        #expect(InkBotDeploymentReceipt(acknowledged: false, readBackMatches: false) == .unknown)
        #expect(InkBotDeploymentReceipt(acknowledged: false, readBackMatches: true) == .unknown)
        #expect(InkBotDeploymentReceipt(acknowledged: true, readBackMatches: false) == .written)
        #expect(InkBotDeploymentReceipt(acknowledged: true, readBackMatches: true) == .verified)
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
