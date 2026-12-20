import UIKit

@MainActor
enum DeviceGrantPrompt {
    static func ask(_ grant: DeviceGrant, request: DeviceAccess.Request, gateway: String) async -> Bool? {
        guard let host = FailureAlert.topmost(MainTabController.current), host.viewIfLoaded?.window != nil,
              UIApplication.shared.applicationState == .active else { return nil }
        let data = disclosure(request.op)
        let title = String(localized: "Share with \(grant.bot)?")
        let recipient = grant.provider.isEmpty
            ? String(localized: "The AI provider is unknown. Your server may forward this data to a third-party AI.")
            : String(localized: "AI provider: \(grant.provider)")
        var parts = [data, String(localized: "Server: \(gateway)"), recipient]
        if !grant.taskID.isEmpty { parts.append(String(localized: "Task: \(grant.taskID)")) }
        let titles = grant.kind.scopes.filter { grant.scopes.contains($0.key) }.map(\.title)
        if !titles.isEmpty { parts.append(titles.formatted(.list(type: .and))) }
        let alert = UIAlertController(title: title, message: parts.joined(separator: "\n\n"), preferredStyle: .alert)
        return await withCheckedContinuation { continuation in
            var completed = false
            var timeout: Task<Void, Never>?
            @MainActor func finish(_ result: Bool?) {
                guard !completed else { return }
                completed = true
                timeout?.cancel()
                let resume = { continuation.resume(returning: result) }
                if let transition = alert.transitionCoordinator, alert.isBeingDismissed {
                    if transition.animate(alongsideTransition: nil, completion: { _ in resume() }) { return }
                }
                if alert.presentingViewController != nil { alert.dismiss(animated: true, completion: resume) }
                else { resume() }
            }
            alert.addAction(UIAlertAction(title: String(localized: "Allow Once"), style: .default) { _ in finish(false) })
            if grant.canRemember {
                let label = grant.taskID.isEmpty ? String(localized: "Always Allow This Access") : String(localized: "Allow for This Task")
                alert.addAction(UIAlertAction(title: label, style: .default) { _ in finish(true) })
            }
            alert.addAction(UIAlertAction(title: String(localized: "Don’t Allow"), style: .cancel) { _ in finish(nil) })
            host.present(alert, animated: true)
            timeout = Task { @MainActor in
                try? await Task.sleep(for: .seconds(90))
                if !Task.isCancelled { finish(nil) }
            }
        }
    }

    nonisolated static func disclosure(_ op: String) -> String {
        switch op {
        case "contacts.search": String(localized: "Share only the contact details you select.")
        case "photos.get": String(localized: "Send the photos you select for AI processing.")
        case "photos.search": String(localized: "Share matching photo metadata, not the images themselves.")
        case "location.get": String(localized: "Share your location or a city you enter.")
        case "calendar.list": String(localized: "Share matching events from your calendar.")
        case "calendar.create": String(localized: "Review the event in Calendar and share whether it was saved.")
        case "reminders.list": String(localized: "Share matching reminders.")
        case "reminders.create", "reminders.update": String(localized: "Review the reminder change and share the result.")
        case "alarms.list": String(localized: "Share your InkBot alarms and timers.")
        case "alarms.cancel": String(localized: "Cancel an InkBot alarm or timer and share the result.")
        case "alarms.set", "alarms.timer": String(localized: "Set an alarm or timer and share the result.")
        case "drafts.create": String(localized: "Review the draft before sending and share its status.")
        default: String(localized: "Share the requested device data.")
        }
    }
}
