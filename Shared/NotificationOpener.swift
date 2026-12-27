// What the notification extension does with one push (port of the web app's NotificationService.didReceive, build 240),
// as a pure function the app's unit tests run with their own keys, faces and counters (`simctl push` never runs an
// extension). Opens a sealed alert: its real words, its chat's stack, its order, its category (Approve/Deny) and the
// plugin's `dispatch` fields; then the bot's face. Anything that can't be opened shows as "New notification" with no
// Approve (nobody saw the command).

import Foundation
import UserNotifications

nonisolated enum NotificationOpener {
    struct Environment {
        var keys: () -> [Data]
        var face: (_ account: String, _ profile: String) -> Data?
        var locked: () -> Bool
        var record: (String) -> Void
        /// The mutes set on this iPhone (Shared/BotMutes.swift), read once per push.
        var mutes: () -> [String: BotMute] = { [:] }
        /// [project-mute] The chats in a project set to Only When It Needs Me or Mute (Shared/ProjectMutes.swift).
        var projectLevels: () -> ProjectMutes.Levels = { [:] }

        static var live: Environment {
            Environment(keys: { PushSealKeys.all() }, face: { PushFaces.face(account: $0, profile: $1) },
                        locked: { PushSealKeys.locked() }, record: { PushAlertDiagnostics.record($0) },
                        mutes: { BotMutes.stored() }, projectLevels: { ProjectMutes.stored() })
        }
    }

    /// The content iOS should show for `content` (as it arrived).
    static func process(_ content: UNNotificationContent, environment env: Environment) -> UNNotificationContent {
        let keys = env.keys()
        guard content.userInfo["seal"] != nil else {
            // Once at least one gateway has PushSeal keys configured — or when Keychain is still locked before
            // first unlock so key presence cannot be verified — reject unsealed remote pushes as untrusted:
            // strip actions/dispatch and show only a safe generic placeholder. Preserve legacy unsealed pass-through
            // only when Keychain is unlocked and zero seal keys exist on this device.
            let locked = env.locked()
            guard keys.isEmpty && !locked else {
                env.record(locked ? "locked" : "unsealed")
                return untrustedUnsealed(content)
            }
            env.record("plain")
            return displayContent(content)
        }
        guard let openedSeal = PushSeal.openWithKey(content.userInfo, keys: keys),
              let alert = PushSeal.alert(openedSeal.inner),
              let opened = content.mutableCopy() as? UNMutableNotificationContent else {
            env.record(env.locked() ? "locked" : PushSeal.failure(content.userInfo, keys: keys))
            return unopened(content)
        }
        let inner = openedSeal.inner
        opened.title = alert.title
        opened.subtitle = alert.subtitle
        opened.body = alert.body
        opened.threadIdentifier = alert.thread
        opened.categoryIdentifier = alert.category
        if let relevance = alert.relevance { opened.relevanceScore = relevance }
        var info = PushSeal.deliveryInfo(content.userInfo, verifiedInner: inner)
        let remote = info["dispatch"] as? [String: Any] ?? [:]
        info[PushSeal.openedProofKey] = PushSeal.proof(dispatch: remote, key: openedSeal.key)
        opened.userInfo = info
        // Before donating a communication intent or treating this as a completed Live Activity.
        let visible = displayContent(opened)
        if suppressed(visible) {
            env.record("opened")
            return visible
        }
        let account = remote["account"] as? String ?? "", profile = remote["profile"] as? String ?? ""
        let face = env.face(account, profile)
        env.record(face == nil && !profile.isEmpty ? "noFace" : "opened")
        let shown = PushFaces.message(visible, sender: visible.title, profile: profile, face: face, chat: visible.subtitle,
                                      conversation: remote["session"] as? String ?? "")
        // A muted bot's finished reply (Bot Info › Mute Notifications): an extension can't drop an alert without
        // Apple's filtering entitlement, so it arrives quietly in Notification Center (no sound, no banner, no wake), as
        // a muted Messages conversation does. Approvals and every other kind keep their alert.
        // [project-mute] The same for a chat whose project is on Only When It Needs Me (finished replies arrive
        // quietly) or Mute (every kind but an approval or a question does).
        let kind = BotMutes.pushKind(remote)
        let loud = BotMutes.allows(kind: kind, account: account, profile: profile, mutes: env.mutes())
            && ProjectMutes.allows(kind: kind, account: account, session: remote["session"] as? String ?? "", levels: env.projectLevels())
        return loud ? shown : quieted(shown)
    }

    // A service extension can't drop a delivered alert. Never donate, badge, route, or offer actions on
    // an internal receipt. Rebuilding from scratch also discards the unfiltered aps.alert and dispatch fields.
    private static let suppressedKey = "inkbot_internal_receipt"

    static func suppressed(_ content: UNNotificationContent) -> Bool {
        content.userInfo[suppressedKey] as? Bool == true
    }

    static func isReceipt(_ content: UNNotificationContent, kind: String) -> Bool {
        if MessageEnvelope.isInternal(kind) || kind == "failed_turn" { return true }
        // An approval may legitimately quote the exact command or data a bot wants permission to use.
        if ["approval", "approval.request", "input", "task", "read", "device"].contains(kind) { return false }
        let remote = content.userInfo["dispatch"] as? [String: Any]
        if remote?["hidden"] as? Bool == true || MessageEnvelope.isInternal(remote?["display_kind"] as? String) {
            return true
        }
        return [content.body, content.subtitle, content.title].contains { value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            // A mixed queue record contains a human message. Never attribute it to a bot's reply.
            return !text.isEmpty && MessageEnvelope.preview(text, role: "assistant") != text
        }
    }

    private static func displayContent(_ content: UNNotificationContent) -> UNNotificationContent {
        let remote = content.userInfo["dispatch"] as? [String: Any]
        let kind = remote?["kind"] as? String ?? content.userInfo["kind"] as? String ?? ""
        if isReceipt(content, kind: kind) {
            let safe = UNMutableNotificationContent()
            safe.title = "InkBot"
            safe.body = String(localized: "New notification")
            safe.interruptionLevel = .passive
            safe.userInfo = [suppressedKey: true]
            return safe
        }
        // Older add-ons append a command, exit code and output tail to process alerts.
        if kind == "backgroundDone", let copy = content.mutableCopy() as? UNMutableNotificationContent {
            if content.body.hasPrefix("Background task failed:") {
                copy.body = String(localized: "Background task failed")
            } else if content.body.hasPrefix("Background task finished:") {
                copy.body = String(localized: "A background task finished")
            } else { return content }
            return copy
        }
        return content
    }

    /// Returns `dispatch` from `opened` only when it came from an authenticated source (a decrypted seal when seal
    /// keys exist, or legacy unsealed delivery only when zero seal keys are configured).
    static func trustedDispatch(in opened: UNNotificationContent, hadSeal: Bool, hasKeys: Bool) -> [String: Any]? {
        if hasKeys {
            guard hadSeal, opened.userInfo["seal"] == nil else { return nil }
        } else if hadSeal, opened.userInfo["seal"] != nil {
            return nil
        }
        return opened.userInfo["dispatch"] as? [String: Any]
    }

    /// The same alert, delivered without sound, banner or screen wake.
    static func quieted(_ content: UNNotificationContent) -> UNNotificationContent {
        guard let copy = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        copy.sound = nil
        copy.interruptionLevel = .passive
        copy.relevanceScore = 0
        return copy
    }

    /// An alert that couldn't be opened says only "New notification", so it offers no Approve and carries no untrusted
    /// `dispatch` or seal proof. Its placeholder says "InkBot".
    static func unopened(_ content: UNNotificationContent) -> UNNotificationContent {
        let renamed = content.title == "Dispatch" || content.title == "InkBot" || content.title == "InkBot"
        let hasExtra = content.userInfo["dispatch"] != nil || content.userInfo["inkbot"] != nil
            || content.userInfo[PushSeal.openedProofKey] != nil
        let isPlaceholder = content.body == "New notification"
        guard renamed || isPlaceholder || !content.categoryIdentifier.isEmpty || hasExtra,
              let copy = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        copy.categoryIdentifier = ""
        if renamed { copy.title = "InkBot" }
        if isPlaceholder { copy.body = String(localized: "New notification") }
        if hasExtra {
            var info = copy.userInfo
            info["dispatch"] = nil
            info["inkbot"] = nil
            info[PushSeal.openedProofKey] = nil
            copy.userInfo = info
        }
        return copy
    }

    /// An unsealed push received while this device holds `PushSealKeys`: replace attacker-controlled alert copy with a
    /// safe placeholder and strip `categoryIdentifier`, `dispatch`, and any forged seal proof.
    static func untrustedUnsealed(_ content: UNNotificationContent) -> UNNotificationContent {
        guard let copy = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        copy.title = "InkBot"
        copy.subtitle = ""
        copy.body = String(localized: "New notification")
        copy.categoryIdentifier = ""
        var info = copy.userInfo
        info["dispatch"] = nil
        info["inkbot"] = nil
        info[PushSeal.openedProofKey] = nil
        copy.userInfo = info
        return copy
    }

    /// iOS's time ran out before the work finished: a sealed alert shows as unopened, an unsealed one is sanitized if
    /// seal keys exist or Keychain is locked, and a legacy plain alert passes through only when unlocked with zero keys.
    static func expired(_ original: UNNotificationContent,
                        hasSealKeys: Bool = !PushSealKeys.all().isEmpty || PushSealKeys.locked(),
                        record: (String) -> Void) -> UNNotificationContent {
        record("expired")
        if original.userInfo["seal"] != nil { return unopened(original) }
        return hasSealKeys ? untrustedUnsealed(original) : displayContent(original)
    }

    /// Time expired after decryption succeeded (for example while waiting on Live Activity teardown): deliver the already-opened
    /// notification rather than discarding it back to the "New notification" sealed placeholder.
    static func expired(_ original: UNNotificationContent, opened: UNNotificationContent?,
                        hasSealKeys: Bool = !PushSealKeys.all().isEmpty || PushSealKeys.locked(),
                        record: (String) -> Void) -> UNNotificationContent {
        if let opened {
            record("expired.opened")
            return opened
        }
        return expired(original, hasSealKeys: hasSealKeys, record: record)
    }
}
