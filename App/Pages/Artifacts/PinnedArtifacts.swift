import UIKit

@MainActor
enum PinActions {
    static func action(pinned: Bool, _ toggle: @escaping () -> Void) -> UIAction {
        let action = UIAction(title: pinned ? String(localized: "Unpin") : String(localized: "Pin"), image: UIImage(systemName: pinned ? "pin.slash" : "pin")) { _ in toggle() }
        action.accessibilityIdentifier = pinned ? "artifact.unpin" : "artifact.pin"
        return action
    }

    static func toggle(_ record: ArtifactRecord, pins: ArtifactPins, from vc: UIViewController?) {
        let id = ArtifactPin.key(profile: record.profile, value: record.value)
        if !pins.isPinned(record), pins.isFull {
            // Audit 863 (08b-6): a pin past the limit is refused and said (it pushed the last pin out unsaid).
            AppLog.trace("pages", "artifact pin refused: \(ArtifactPins.limit) pinned")
            showLimit(in: vc)
            return
        }
        let was = pins.pins.firstIndex { $0.id == id }.map { (index: $0, pin: pins.pins[$0]) }
        let now = pins.toggle(record)
        Haptics.play(now ? .success : .soft)
        AppLog.trace("pages", "artifact \(now ? "pinned" : "unpinned") (\(record.kind.rawValue))")
        guard let vc else { return }
        if !now, let was {
            UndoPill.show(label: String(localized: "Unpinned “\(was.pin.name)”"), in: vc) { [weak pins, weak vc] in
                guard let pins else { return }
                pins.restore(was.pin, at: was.index)
                guard pins.isPinned(record) else { return showLimit(in: vc) }
                AppLog.trace("pages", "artifact unpin undone")
            }
        } else if now, vc is ArtifactsViewController {
            InkBotAnnounce.say(String(localized: "Pinned"))
        } else {
            PagesHUD.show(now ? String(localized: "Pinned") : String(localized: "Unpinned"), symbol: now ? "pin.fill" : "pin.slash", from: vc)
        }
    }

    private static func showLimit(in page: UIViewController?) {
        guard let page else { return }
        switch page {
        case let library as ArtifactsViewController:
            PagesHaptics.error()
            library.showPinLimit()
        case let chat as ChatViewController:
            PagesHaptics.error()
            chat.showLongNotice(fullDetail)
        default:
            guard page.viewIfLoaded?.window != nil else { return }
            FailureAlert.present(title: fullWords, reason: fullDetail, from: page)
        }
    }

    static let fullWords = String(localized: "Pin Limit Reached")
    static var fullDetail: String { String(localized: "Unpin one to pin another (\(ArtifactPins.limit) at most).") }

    /// Owner 2026-11-02 ("artifacts saved from email footers … Remove them"): hides the artifact from every list, in every
    /// chat that names it, and unpins it. The file or link itself is untouched.
    static func removeAction(_ remove: @escaping () -> Void) -> UIAction {
        let action = UIAction(title: String(localized: "Remove"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in remove() }
        action.accessibilityIdentifier = "artifact.remove"
        return action
    }

    static func remove(_ record: ArtifactRecord, hidden: ArtifactHidden, pins: ArtifactPins, from vc: UIViewController?) {
        hidden.hide(record, pins: pins)
        Haptics.play(.soft)
        AppLog.trace("pages", "artifact removed (\(record.kind.rawValue))")
        if vc is ArtifactsViewController {
            InkBotAnnounce.say(String(localized: "Removed"))
        } else if let vc {
            PagesHUD.show(String(localized: "Removed"), symbol: "trash", from: vc)
        }
    }

    static func confirmRemove(_ record: ArtifactRecord, hidden: ArtifactHidden, pins: ArtifactPins,
                              from vc: UIViewController, source: UIView?) {
        TextPrompt.confirm(title: removeTitle(record.label), message: removeMessage, action: String(localized: "Remove Artifact"),
                           style: .actionSheet, from: vc, sourceView: source) { [weak vc] in
            remove(record, hidden: hidden, pins: pins, from: vc)
        }
    }

    /// The Remove question, worded as the Delete questions are: what goes, what stays, and that it can't be undone.
    static func removeTitle(_ name: String) -> String { name.isEmpty ? String(localized: "Remove This Artifact?") : String(localized: "Remove “\(name)”?") }
    static let removeMessage = String(localized: "It’s removed from Artifacts and Bot Info in every chat that names it. ")
        + String(localized: "The file or link itself isn’t deleted. This can’t be undone.")

    /// A swipe reveals Remove. Only a tap opens the confirmation.
    static func removeSwipe(_ confirm: @escaping () -> Void) -> UISwipeActionsConfiguration {
        let action = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { _, _, done in confirm(); done(false) }
        action.image = UIImage(systemName: "trash.fill")
        action.backgroundColor = InkBotPalette.actionRed
        let config = UISwipeActionsConfiguration(actions: [action])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    /// A file a chat names, as an Artifacts record (for Pin from a chat).
    static func record(path: String, name: String, kind: ArtifactRecord.Kind? = nil, context: MediaContext,
                       sessionId: String?, sessionTitle: String) -> ArtifactRecord {
        let kind = kind ?? ArtifactCollector.kind(path)
        let session = sessionId ?? context.storedSessionId ?? ""
        return ArtifactRecord(id: "chat:" + path, kind: kind, value: path, href: ArtifactCollector.href(path),
                              label: name.isEmpty ? ArtifactCollector.label(path, kind: kind) : name, sessionId: session,
                              profile: context.profile, sessionTitle: sessionTitle, timestamp: Date().timeIntervalSince1970 * 1000)
    }
}
