import CryptoKit
import Foundation

/// A confirmation is bound to exactly one account, profile and live store.
nonisolated struct InkBotDeploymentScope: Equatable {
    let accountID: String
    let profileID: String
    let storeID: ObjectIdentifier

    static func historyKey(accountID: String?, profileID: String) -> String {
        // Keep the existing local history namespace without persisting raw account/profile data.
        let key = Data(((accountID ?? "") + "\u{0}" + profileID).utf8)
        return "inkbot.deployment." + Data(SHA256.hash(data: key)).base64EncodedString()
    }
}

nonisolated enum InkBotDeploymentStatus: Equatable {
    case checking, disconnected, readOnly, needsCheck(hasKnownFeatures: Bool), changes(Int), ready, noChanges

    nonisolated enum PrimaryAction: Equatable {
        case progress, none, recheck, reviewPlugins(Int), reviewSkills, checkUpdates
    }

    func primaryAction(pluginChanges: Int, hasSkills: Bool) -> PrimaryAction {
        switch self {
        case .checking: return .progress
        case .readOnly: return .none
        case .needsCheck, .disconnected: return .recheck
        case .changes, .ready, .noChanges:
            if pluginChanges > 0 { return .reviewPlugins(pluginChanges) }
            return hasSkills ? .reviewSkills : .checkUpdates
        }
    }

    init(connected: Bool, writeAllowed: Bool, checked: Bool, busy: Bool, pluginInventoryOK: Bool, catalogOK: Bool,
         expectedPlugins: Set<String>, verifiedPlugins: Set<String>, changes: Int, actionBlocked: Bool, knownFeatures: Bool) {
        if busy { self = .checking }
        else if !connected { self = .disconnected }
        else if !writeAllowed { self = .readOnly }
        // If one of the read paths failed, never imply "no updates"/"all ready" from an empty result.
        else if !checked || !pluginInventoryOK || !catalogOK || actionBlocked { self = .needsCheck(hasKnownFeatures: checked && knownFeatures) }
        else if changes > 0 { self = .changes(changes) }
        else if !expectedPlugins.isEmpty, expectedPlugins == verifiedPlugins { self = .ready }
        else { self = .noChanges }
    }
}

nonisolated enum InkBotDeploymentReceipt: Equatable {
    case verified, written, unknown

    init(acknowledged: Bool, readBackMatches: Bool) {
        if !acknowledged { self = .unknown }
        else { self = readBackMatches ? .verified : .written }
    }
}
