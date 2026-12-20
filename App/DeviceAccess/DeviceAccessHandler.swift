// [device-access] One kind's side of Device Access on this device: iOS's permission for it, and the requests it
// answers. DeviceAccessCenter runs a request only after DeviceAccess.check allowed it (the kind is shared and one of
// the request's switches is on); the handler still keeps to the switches it's given (Contacts' details, Health's
// kinds of data, Location's precision). A request may arrive while the app is in the background on a silent push,
// with about 30 seconds to answer: a handler answers within `DeviceAccessCenter.answerSeconds`, or the center
// answers "took too long" for it. Logs say what kind of request it was and how it ended, never what was asked or found.

import UIKit

enum DeviceAccessPermission: Equatable, Sendable {
    /// Allowed, or no persistent grant needed.
    case allowed
    /// Allowed for part (selected photos; Location while using the app).
    case limited
    case notAsked
    case denied
}

protocol DeviceAccessHandler {
    static var kind: DeviceAccess.Kind { get }
    /// iOS's permission as the page shows it.
    static var permission: DeviceAccessPermission { get }
    /// Asked when a switch is turned on (`key` is the switch). false keeps the switch off: refused, or not possible.
    static func requestPermission(turningOn key: String) async -> Bool
    /// Words for the page about the permission (part allowed, how to change it), or nil.
    static var permissionNote: String? { get }
    /// Why switch `key` can't be on on this device at all (no Messages composer on the Mac, no motion sensing), or nil.
    static func unsupported(_ key: String) -> String?
    /// One request the phone allowed, with the switches of its kind that are on.
    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer
}

extension DeviceAccessHandler {
    static var permissionNote: String? { nil }
    static func unsupported(_ key: String) -> String? { nil }
}

enum DeviceAccessHandlers {
    static func handler(_ kind: DeviceAccess.Kind) -> any DeviceAccessHandler.Type {
        switch kind {
        case .contacts: ContactsAccess.self
        case .location: LocationAccess.self
        case .reminders: RemindersAccess.self
        case .calendar: CalendarAccess.self
        case .alarms: AlarmsAccess.self
        case .photos: PhotosAccess.self
        case .health: HealthAccess.self
        case .motion: MotionAccess.self
        case .music: MusicAccess.self
        case .drafts: DraftsAccess.self
        }
    }
}

/// Each request needs a fresh selection, not an address book grant.
enum ContactsAccess: DeviceAccessHandler {
    static let kind = DeviceAccess.Kind.contacts
    static var permission: DeviceAccessPermission { .allowed }
    static func requestPermission(turningOn key: String) async -> Bool { true }

    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer {
        guard request.op == "contacts.search" else { return .unavailable(DeviceAccess.unknownWords) }
        guard let plan = DeviceAccess.contactsPlan(request, shared: scopes) else { return .failed("Nothing to look up.") }
        let asked = request.strings("fields")
        let fields = plan.fields.filter { asked.isEmpty || asked.contains($0.rawValue) }
        guard !fields.isEmpty else { return .unavailable(DeviceAccess.notAllowedWords(.contacts)) }
        return await ContactsLookup(fields: fields).pick()
    }
}

/// Both system pickers have weak delegates. Retain the session through cancellation and resolve only once,
/// including on swipe dismissal or when the center times out during an iCloud download.
@MainActor class DeviceSelection: NSObject, UIAdaptivePresentationControllerDelegate {
    private weak var picker: UIViewController?
    private var pending: CheckedContinuation<DeviceAccess.Answer, Never>?
    var loading: Progress?

    func present(_ controller: UIViewController) async -> DeviceAccess.Answer {
        guard let window = UIApplication.shared.inkBotKeyWindow, window.windowScene?.activationState == .foregroundActive,
              var host = window.rootViewController else { return .unavailable("Open the app to choose.") }
        while let next = host.presentedViewController { host = next }
        guard !host.isBeingDismissed, !(host is UIAlertController), host.viewIfLoaded?.window != nil else {
            return .unavailable("The picker can’t be opened right now.")
        }
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending = continuation
                guard !Task.isCancelled else { cancel(); return }
                picker = controller
                controller.presentationController?.delegate = self
                host.present(controller, animated: true)
                if controller.presentingViewController == nil { cancel() }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
        return Task.isCancelled ? .unavailable("Selection cancelled.") : answer
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { cancel() }

    func cancel() {
        guard pending != nil else { return }
        loading?.cancel()
        if let picker, !picker.isBeingDismissed { picker.dismiss(animated: true) }
        finish(.unavailable("Selection cancelled."))
    }

    func finish(_ answer: DeviceAccess.Answer) {
        let continuation = pending
        pending = nil
        loading = nil
        continuation?.resume(returning: answer)
    }
}
