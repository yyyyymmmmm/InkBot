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

nonisolated enum InkBotDeploymentReceipt: Equatable {
    case verified, written, failed, unknown

    init(acknowledged: Bool, readBackMatches: Bool, rejected: Bool = false) {
        if !acknowledged { self = rejected ? .failed : .unknown }
        else { self = readBackMatches ? .verified : .written }
    }
}

/// A feature can be disabled, waiting for activation or missing permission even
/// when its files are up to date. None of these conditions is a release check.
nonisolated enum InkBotServiceState: Equatable, Sendable {
    case ready, off, pendingActivation, incompatible, unsupported, needsSetup, needsPermission
    case restricted, paused, unavailable, unknown

    var label: String? {
        switch self {
        case .ready, .unknown: nil
        case .off: String(localized: "Off")
        case .pendingActivation: String(localized: "Pending activation")
        case .incompatible: String(localized: "Incompatible")
        case .unsupported: String(localized: "Not supported")
        case .needsSetup: String(localized: "Setup needed")
        case .needsPermission: String(localized: "Permission needed")
        case .restricted: String(localized: "No access")
        case .paused: String(localized: "Paused")
        case .unavailable: String(localized: "Temporarily unavailable")
        }
    }

    var detail: String {
        switch self {
        case .ready, .unknown: ""
        case .off: String(localized: "Off")
        case .pendingActivation: String(localized: "The new version hasn’t taken effect yet.")
        case .incompatible: String(localized: "This feature needs a compatible extension update.")
        case .unsupported: String(localized: "Screen sharing requires a Mac.")
        case .needsSetup: String(localized: "Finish setting up Screen Sharing on your Mac.")
        case .needsPermission: String(localized: "Allow screen recording for InkBot on your Mac.")
        case .restricted: String(localized: "This agent doesn’t have screen access.")
        case .paused: String(localized: "Resume screen sharing on your Mac.")
        case .unavailable: String(localized: "Temporarily unavailable")
        }
    }

    var deploymentState: String {
        switch self {
        case .ready, .off: "current"
        case .pendingActivation: "restart"
        case .unknown, .unavailable: "unavailable"
        default: "blocked"
        }
    }

    /// Accept both the typed health response and older helpers' human-readable blockers.
    /// A failed adapter check predates any TCC prompt; sending the user to System Settings
    /// in that case cannot fix the service.
    private static func screen(_ value: JSONValue) -> Self {
        switch value["state"]?.string {
        case "unsupported": return .unsupported
        case "incompatible": return .incompatible
        case "unavailable": return .unavailable
        default: break
        }
        if let platform = value["platform"]?.nonEmptyString, platform != "darwin" { return .unsupported }
        if value["drift"]?.array?.isEmpty == false { return .incompatible }
        guard value["installed"]?.bool == true else { return .unavailable }
        if value["enabled"]?.bool == false || value["state"]?.string == "off" { return .off }
        if value["profileAllowed"]?.bool == false { return .restricted }
        switch value["state"]?.string {
        case "needs_setup": return .needsSetup
        case "needs_permission": return .needsPermission
        case "restricted": return .restricted
        case "paused": return .paused
        case "ready", nil: break
        default: return .unavailable
        }
        if value["helper"]?["tcc"]?["screen"]?.bool == false { return .needsPermission }
        if let problem = value["blocker"]?.nonEmptyString {
            if problem.hasPrefix("Allow Screen Recording") { return .needsPermission }
            if problem.hasPrefix("Sharing was stopped") { return .paused }
            if problem.hasPrefix("Screen sharing is not enabled for this bot") { return .restricted }
            if problem.hasPrefix("The InkBot-Screen helper") { return .needsSetup }
            return .unavailable
        }
        return value["enabled"]?.bool == true ? .ready : .unavailable
    }

    static func read(id: String, installed: String, response value: JSONValue) -> Self {
        guard InkBotPluginDeployment.ids.contains(id), value["ok"]?.bool != false else { return .unavailable }
        if id == "inkbot-browser" {
            guard value["ok"]?.bool == true, value["plugin"] == nil || value["plugin"]?.string == id else { return .unavailable }
            if value["drift"]?.array?.isEmpty == false { return .incompatible }
            guard value["installed"]?.bool == true else { return .unavailable }
        } else if value["plugin"]?.string != id { return .unavailable }

        let running = value[id == "inkbot-bridge" ? "pluginVersion" : "version"]?.string
        var state: Self = .ready
        if id == "inkbot-screen" {
            guard value["ok"]?.bool == true else { return .unavailable }
            state = screen(value)
            // Legacy screen adapters expose no version. Preserve a meaningful blocker,
            // even when the newly installed version has not loaded yet.
            if running == nil || (state != .ready && state != .off) { return state }
        }
        guard InkBotPluginDeployment.validVersion(installed), let running,
              InkBotPluginDeployment.validVersion(running) else { return .unavailable }
        if id == "inkbot-proactive", let activation = value["activation"]?.string {
            guard activation == "current" || activation == "pending" else { return .unavailable }
            guard let disk = value["installedVersion"]?.string, InkBotPluginDeployment.validVersion(disk),
                  AddOnChanges.compareVersions(disk, installed) == 0 else { return .unavailable }
            if activation == "pending" { return .pendingActivation }
        }
        if AddOnChanges.compareVersions(running, installed) != 0 { return .pendingActivation }
        if id == "inkbot-proactive" {
            guard let enabled = value["enabled"]?.bool else { return .unavailable }
            return enabled ? .ready : .off
        }
        return state
    }
}

/// Never infer a suite version from just one component, or declare a mixed
/// installation current merely because one plugin has the latest number.
nonisolated struct InkBotSuiteStatus: Equatable, Sendable {
    let installedVersion: String?
    let availableVersion: String?
    let pendingActivation: Bool
    let releaseKnown: Bool
    let isCurrent: Bool

    init(plugins: [InkBotPluginDeployment.Item]) {
        let pending = plugins.contains { $0.service == .pendingActivation }
        let allIDs = InkBotPluginDeployment.ids
        let complete = plugins.count == allIDs.count && Set(plugins.map(\.id)) == allIDs
        let versions = Set(plugins.compactMap(\.installedVersion))
        let installed: String? = complete && plugins.allSatisfy { $0.installedVersion != nil } && versions.count == 1
            ? versions.first.flatMap { InkBotPluginDeployment.validVersion($0) ? $0 : nil } : nil
        let tags = Set(plugins.compactMap(\.releaseTag))
        let suite: String? = tags.count == 1 ? tags.first.flatMap(InkBotReleaseFeed.bundleVersion) : nil
        let known = complete && suite != nil && plugins.allSatisfy { $0.releaseKnown && $0.releaseTag != nil }
        let wouldDowngrade = plugins.contains { item in
            guard let existing = item.installedVersion, let target = item.releaseVersion else { return false }
            return (AddOnChanges.compareVersions(existing, target) ?? 1) > 0
        }
        installedVersion = installed
        pendingActivation = pending
        releaseKnown = known
        availableVersion = known && !wouldDowngrade && plugins.contains { $0.hasReleaseChange } ? suite : nil
        isCurrent = known && !pending && installed == suite && plugins.allSatisfy {
            $0.installedVersion == $0.releaseVersion && $0.service != .unavailable && $0.service != .unknown
        }
    }
}
