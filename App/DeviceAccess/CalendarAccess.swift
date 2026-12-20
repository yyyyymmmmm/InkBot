// [device-access] EventKitUI owns creation. Only a separately approved list request reads Calendar.

import EventKit
import EventKitUI
import Foundation
import UIKit

enum CalendarAccess: DeviceAccessHandler {
    static let kind = DeviceAccess.Kind.calendar

    static var permission: DeviceAccessPermission { EventKitAccess.permission(for: .event) }

    static func requestPermission(turningOn key: String) async -> Bool {
        if key == "write" { return true }
        return await EventKitAccess.requestEvents()
    }

    static var permissionNote: String? {
        guard EventKitAccess.permission(for: .event) == .limited else { return nil }
        return String(localized: "\(AppIdentity.current.displayName) can add events but not see them. Turn on Full Access in \(DeviceWord.settingsApp) to let it see them.")
    }

    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer {
        guard !Task.isCancelled else { return .failed("Cancelled.") }
        switch request.op {
        case "calendar.create" where scopes.contains("write"):
            guard let plan = DeviceAccess.calendarCreatePlan(request) else {
                return .failed("An event needs a “title” and a “start.”")
            }
            // Never look up the default or named calendar here. The user selects it in the system editor.
            let store = EKEventStore()
            let event = EKEvent(eventStore: store)
            event.title = plan.title
            event.startDate = plan.start
            event.endDate = plan.end
            event.isAllDay = plan.allDay
            event.location = plan.location
            event.notes = plan.notes
            let editor = EKEventEditViewController()
            editor.eventStore = store
            editor.event = event
            let review = EventKitReview()
            editor.editViewDelegate = review
            return editorAnswer(saved: await review.present(editor))
        case "calendar.list" where scopes.contains("read"):
            return await CalendarWork.list(request)
        default: return .unavailable(DeviceAccess.notAllowedWords(kind))
        }
    }

    static func editorAnswer(saved: Bool) -> DeviceAccess.Answer {
        saved ? .done(["saved": true]) : .failed("Cancelled.")
    }
}

/// One foreground presentation. A timeout cancels the editor itself, not just the waiting task.
@MainActor final class EventKitReview: NSObject, EKEventEditViewDelegate, UIAdaptivePresentationControllerDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private weak var sheet: UIViewController?

    func present(_ controller: UIViewController) async -> Bool {
        guard !Task.isCancelled, let host = FailureAlert.topmost(MainTabController.current),
              host.viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
              !host.isBeingDismissed, host.presentedViewController == nil, !(host is UIAlertController) else { return false }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                sheet = controller
                NotificationCenter.default.addObserver(self, selector: #selector(backgrounded(_:)),
                                                       name: UIApplication.didEnterBackgroundNotification, object: nil)
                host.present(controller, animated: true) { [weak self, weak controller] in
                    // UIKit may ignore a dismissal requested during the presentation transition.
                    if self?.continuation == nil { controller?.dismiss(animated: false) }
                }
                controller.presentationController?.delegate = self
                if controller.presentingViewController == nil || Task.isCancelled { cancel() }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func confirm(title: String, message: String, action: String) async -> Bool {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { [weak self] _ in self?.finish(false) })
        alert.addAction(UIAlertAction(title: action, style: .default) { [weak self] _ in self?.finish(true) })
        return await present(alert)
    }

    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
        finish(action == .saved, dismiss: true)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { finish(false) }

    @objc private func backgrounded(_ notification: Notification) { cancel() }

    private func cancel() {
        guard continuation != nil else { return }
        (sheet as? EKEventEditViewController)?.cancelEditing()
        finish(false, dismiss: true)
    }

    private func finish(_ confirmed: Bool, dismiss: Bool = false) {
        guard let continuation else { return }
        self.continuation = nil
        NotificationCenter.default.removeObserver(self)
        if dismiss { sheet?.dismiss(animated: true) }
        continuation.resume(returning: confirmed)
    }
}

nonisolated enum CalendarWork {
    @concurrent static func list(_ request: DeviceAccess.Request) async -> DeviceAccess.Answer {
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return .unavailable(DeviceAccess.notAllowedWords(.calendar))
        }
        let plan = DeviceAccess.calendarListPlan(request)
        guard plan.end > plan.start else { return .list("events", []) }
        let store = EventKitAccess.store
        var calendars: [EKCalendar]?
        if let name = plan.calendar {
            let matches = store.calendars(for: .event).filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
            guard !matches.isEmpty else { return .list("events", []) }
            calendars = matches
        }
        let predicate = store.predicateForEvents(withStart: plan.start, end: plan.end, calendars: calendars)
        var items: [JSONValue] = []
        for event in store.events(matching: predicate) {
            guard !Task.isCancelled else { return .failed("Cancelled.") }
            guard let row = item(event, search: plan.search) else { continue }
            if items.count == plan.limit { return .list("events", items, more: true) }
            items.append(row)
        }
        return .list("events", items)
    }

    static func item(_ event: EKEvent, search: String?) -> JSONValue? {
        guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
        let title = event.title ?? ""
        if let search, !title.localizedCaseInsensitiveContains(search) { return nil }
        return .object(["title": .string(title), "start": .string(DeviceAccess.stamp(start)),
                        "end": .string(DeviceAccess.stamp(end)), "all_day": .bool(event.isAllDay)])
    }
}
