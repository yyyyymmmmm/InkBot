// InkBot's own identity (project.yml): one bundle id (com.inkbot.app), URL scheme (inkbot://), Keychain
// service and App Group. The upstream dual identity (native/original) is retired. The build writes the
// values into Info.plist (InkBotKeychainService…); everything that needs them reads them here: the
// Keychain item of the sign-in, the pending sign-out mark, the URL scheme, the App Group and whether
// push can work at all (only a build provisioned for APNs, INKBOT_APNS, registers).

import Foundation

nonisolated struct AppIdentity: Sendable, Equatable {
    var bundleId: String
    var keychainService: String
    var signedOutKey: String
    var urlScheme: String
    var appGroup: String?
    var displayName: String

    /// InkBot's bundle id (project.yml HQ_APP_BUNDLE_ID).
    static let appBundleId = "com.inkbot.app"

    static let inkBot = AppIdentity(bundleId: appBundleId,
                                    keychainService: "com.inkbot.app.gateway", signedOutKey: "inkbot.vault.signedOut",
                                    urlScheme: "inkbot", appGroup: "group.com.inkbot.app", displayName: "InkBot")

    /// This build's identity, from Info.plist (a test host without the keys reads as InkBot's own).
    static let current: AppIdentity = from(Bundle.main.infoDictionary ?? [:], bundleId: Bundle.main.bundleIdentifier)

    static func from(_ info: [String: Any], bundleId: String?) -> AppIdentity {
        var identity = Self.inkBot
        if let bundleId, !bundleId.isEmpty { identity.bundleId = bundleId }
        if let service = info["InkBotKeychainService"] as? String, !service.isEmpty { identity.keychainService = service }
        if let key = info["InkBotSignedOutKey"] as? String, !key.isEmpty { identity.signedOutKey = key }
        if let group = info["InkBotAppGroup"] as? String { identity.appGroup = group.isEmpty ? nil : group }
        if let name = info["CFBundleDisplayName"] as? String, !name.isEmpty { identity.displayName = name }
        if let types = info["CFBundleURLTypes"] as? [[String: Any]],
           let scheme = (types.first?["CFBundleURLSchemes"] as? [String])?.first, !scheme.isEmpty { identity.urlScheme = scheme }
        return identity
    }

    /// Enable only in an InkBot target provisioned for APNs and the matching notification extension.
    var usesInkBotBridge: Bool { bundleId == Self.appBundleId }
    var canPush: Bool {
        #if INKBOT_APNS
        return usesInkBotBridge
        #else
        return false
        #endif
    }
}
