// [offline] DEBUG-only launch arguments for the offline stream's UI tests and screenshots (compiled out of Release;
// docs/spec/3x-offline.md §8). None carries a secret.
//
// - `-InkBotDebugResetCaches YES`            forget the local caches (lists, transcripts, the remembered chat), keep the
//                                        saved sign-ins: the state after an app update that wiped caches
// - `-InkBotDebugRestoreFailure <code>`      the saved sign-in "cannot be opened" with that Keychain reason
//                                        (keychain-locked | keychain-unavailable | keychain-unreadable), until Try Again
//                                        has been used `-InkBotDebugRestoreFailureCount <n>` times (default: for good)
// - `-InkBotDebugOfflineReason <code>`       the offline screen words itself for that reason whatever the connection met
//                                        (tls and tailscale-off cannot be produced against a loopback stand-in)
// - `-InkBotDebugStorageFailure YES|switch`  the account's storage check fails (the storage sentence): always, or only
//                                        before a gateway switch
// - `-InkBotDebugPowerSaving YES|NO`         Low Power Mode on or off for the polls (simctl cannot toggle it)
// - `-InkBotDebugProcessClaim <stored id>:<process id>`  a running background-process claim for that chat (the claim
//                                        source is the composer stream's row L461)
// - `-InkBotDebugLaunchHold <seconds>`       keep the launch screen up that long (screenshots of its states)
// - `-InkBotDebugExposeStatus YES`           the offline screen's visible countdown is readable by UI tests (VoiceOver
//                                        hears fixed words, never the number, so tests could not see it otherwise)
// With `-InkBotDebugExposeStatus YES` the window also carries a one-point element "debug.activations" whose value counts
// the activations that were returns and the ones that were not ("returns=1 moments=2"), so a UI test can tell that a
// pull of the notification shade really reached `sceneDidBecomeActive`.
// [settings] … and "debug.power" ("saving still" / "normal moving"). `notifyutil -p hqn.power.toggle` (or the same
// Darwin notification posted by a UI test) flips saving while the app runs.

#if DEBUG
import UIKit

enum OfflineDebug {
    private static var defaults: UserDefaults { .standard }
    private static var restoreFailuresServed = 0

    static func applyBeforeLaunch() {
        if defaults.bool(forKey: "InkBotDebugResetCaches") {
            TranscriptCache.shared.purgeAll()
            try? FileManager.default.removeItem(at: AppModel.listsCacheDirectory)
            LaunchChatMemory.shared.forgetAll()
        }
        if defaults.object(forKey: "InkBotDebugPowerSaving") != nil {
            PowerState.shared.override = defaults.bool(forKey: "InkBotDebugPowerSaving")
        }
        // [settings] `xcrun simctl spawn <UDID> notifyutil -p hqn.power.toggle` flips saving while the app runs
        // (docs/spec/3x-settings.md §3: simctl cannot toggle Low Power Mode).
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Task { @MainActor in PowerState.shared.toggleOverride() }
        }, "hqn.power.toggle" as CFString, nil, .deliverImmediately)
    }

    /// The Keychain failure a restore should pretend to meet, nil once the scripted count is spent.
    static func restoreFailure() -> GatewayFailure? {
        guard let code = defaults.string(forKey: "InkBotDebugRestoreFailure"), let failure = GatewayFailure.forCode(code),
              OfflineCopy.keychainReasons.contains(code) else { return nil }
        let limit = defaults.object(forKey: "InkBotDebugRestoreFailureCount") == nil ? Int.max : defaults.integer(forKey: "InkBotDebugRestoreFailureCount")
        guard restoreFailuresServed < limit else { return nil }
        restoreFailuresServed += 1
        return failure
    }

    static var offlineReason: String? { defaults.string(forKey: "InkBotDebugOfflineReason").flatMap { $0.isEmpty ? nil : $0 } }
    static var storageFailure: Bool { defaults.string(forKey: "InkBotDebugStorageFailure") == "YES" }
    static var launchHold: TimeInterval { defaults.double(forKey: "InkBotDebugLaunchHold") }
    static var exposesStatus: Bool { defaults.bool(forKey: "InkBotDebugExposeStatus") }

    private static var returns = 0
    private static var moments = 0
    private static weak var activationsView: UIView?

    /// An activation happened (`returned`: it followed the background or was the first).
    static func noteActivation(returned: Bool, in window: UIWindow?) {
        guard exposesStatus, let window else { return }
        if returned { returns += 1 } else { moments += 1 }
        let view = activationsView ?? {
            let view = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = true
            view.accessibilityIdentifier = "debug.activations"
            activationsView = view
            return view
        }()
        if view.superview !== window { window.addSubview(view) }
        view.accessibilityValue = "returns=\(returns) moments=\(moments)"
    }

    // [settings] With `-InkBotDebugExposeStatus YES` the window also carries "debug.power": "saving" or "normal", and
    // whether heads and decorative loops are held still ("saving still" / "normal moving"), kept current as the
    // power state changes (docs/spec/3x-settings.md §3).
    private static weak var powerView: UIView?
    private static var powerWatch: NSObjectProtocol?

    private static func writePower() {
        powerView?.accessibilityValue = (PowerState.shared.saving ? "saving" : "normal")
            + (HeadMotionSettings.shared.isStill && InkBotMotion.decorativeStill ? " still" : " moving")
    }

    static func notePower(in window: UIWindow?) {
        guard exposesStatus, let window else { return }
        let view = powerView ?? {
            let view = UIView(frame: CGRect(x: 1, y: 0, width: 1, height: 1))
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = true
            view.accessibilityIdentifier = "debug.power"
            powerView = view
            return view
        }()
        if view.superview !== window { window.addSubview(view) }
        writePower()
        if powerWatch == nil {
            // After the heads' own observer (registered when the first head was made), so the value is the settled one.
            powerWatch = NotificationCenter.default.addObserver(forName: PowerState.changed, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { Self.writePower() }
                    }
                }
            }
        }
    }

    /// `<stored id>:<process id>` → the two halves.
    static var processClaim: (stored: String, process: String)? {
        guard let raw = defaults.string(forKey: "InkBotDebugProcessClaim"), let colon = raw.lastIndex(of: ":") else { return nil }
        let stored = String(raw[..<colon]), process = String(raw[raw.index(after: colon)...])
        return stored.isEmpty || process.isEmpty ? nil : (stored, process)
    }
}
#endif
