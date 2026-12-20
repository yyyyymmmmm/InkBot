// [device-access] Reminders for Device Access (docs/device-access.md): EventKit's own reminders, read within See and
// written within Add, Edit & Complete. This file is the main-actor side iOS asks permission through and
// DeviceAccessCenter calls; RemindersWork (nonisolated, off the main thread: EventKit's own calls are synchronous
// under the hood, same pattern as ContactsLookup) does the actual fetching and saving. EventKitAccess holds the one
// EKEventStore Reminders and Calendar share.

import EventKit
import Foundation
import UIKit

/// A value to send across a continuation that isn't itself `Sendable` (EventKit's own classes aren't marked so, but
/// are safe to read on whichever thread a completion handler calls back on).
nonisolated struct SendableBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// EventKit's own store and permission, shared by Reminders and Calendar (one store is enough).
nonisolated enum EventKitAccess {
    nonisolated(unsafe) static let store = EKEventStore()

    static func permission(for type: EKEntityType) -> DeviceAccessPermission {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: .allowed
        case .writeOnly: .limited
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    @concurrent static func requestReminders() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .notDetermined { _ = try? await store.requestFullAccessToReminders() }
        // Raw EventKit status: `DeviceAccessPermission`'s Equatable conformance is main-actor isolated.
        let status = EKEventStore.authorizationStatus(for: .reminder)
        return status == .fullAccess
    }

    @concurrent static func requestEvents() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined { _ = try? await store.requestFullAccessToEvents() }
        let status = EKEventStore.authorizationStatus(for: .event)
        return status == .fullAccess
    }
}

enum RemindersAccess: DeviceAccessHandler {
    static let kind = DeviceAccess.Kind.reminders

    static var permission: DeviceAccessPermission { EventKitAccess.permission(for: .reminder) }

    static func requestPermission(turningOn key: String) async -> Bool { await EventKitAccess.requestReminders() }

    static var permissionNote: String? {
        guard EventKitAccess.permission(for: .reminder) == .limited else { return nil }
        return String(localized: "\(AppIdentity.current.displayName) can add reminders but not see them. Turn on Full Access in \(DeviceWord.settingsApp) to let it see them.")
    }

    static func answer(_ request: DeviceAccess.Request, scopes: Set<String>) async -> DeviceAccess.Answer {
        guard !Task.isCancelled else { return .failed("Cancelled.") }
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            return .unavailable(DeviceAccess.notAllowedWords(kind))
        }
        switch request.op {
        case "reminders.list" where scopes.contains("read"):
            return await RemindersWork.list(request)
        case "reminders.create", "reminders.update":
            guard scopes.contains("write") else { return .unavailable(DeviceAccess.notAllowedWords(kind)) }
            guard let review = await RemindersWork.preview(request) else {
                return .failed("Check the reminder, list and requested changes.")
            }
            let action = review.previous == nil ? String(localized: "Add") : String(localized: "Update")
            let title = String(localized: "Reminder") + " · " + action
            let bot = DeviceAccessCenter.shared.botName(request.bot)
            var lines = [String(localized: "Account") + ": " + review.account,
                         String(localized: "List") + ": " + review.list,
                         review.next.preview(previous: review.previous)]
            if !bot.isEmpty { lines.insert(String(localized: "Agent") + ": " + bot, at: 0) }
            guard !Task.isCancelled,
                  await EventKitReview().confirm(title: title, message: lines.joined(separator: "\n"), action: action),
                  !Task.isCancelled, UIApplication.shared.applicationState == .active,
                  DeviceAccessCenter.shared.settings.scopes(.reminders).contains("write") else { return .failed("Cancelled.") }
            return await RemindersWork.save(request, approved: review)
        default: return .unavailable(DeviceAccess.unknownWords)
        }
    }
}

/// Only values, never live EventKit objects, cross the human review interval.
nonisolated struct ReminderFields: Equatable, Sendable {
    var title: String
    var notes: String?
    var due: DateComponents?
    var priority: Int
    var completed: Bool

    func applying(_ change: DeviceAccess.ReminderUpdatePlan) -> Self {
        var next = self
        if let title = change.title { next.title = title }
        if let notes = change.notes { next.notes = notes }
        if let due = change.due {
            next.due = due.map { DeviceAccess.reminderDueComponents($0, hasTime: change.dueHasTime) }
        }
        if let priority = change.priority { next.priority = priority.ekPriority }
        if let completed = change.completed { next.completed = completed }
        return next
    }

    private var dueText: String {
        guard let due = DeviceAccess.reminderDue(due) else { return String(localized: "No Due Date") }
        return due.date.formatted(date: .abbreviated, time: due.hasTime ? .standard : .omitted)
    }

    private var priorityText: String {
        switch DeviceAccess.ReminderPriority(ekPriority: priority) {
        case .high: String(localized: "High")
        case .medium: String(localized: "Medium")
        case .low: String(localized: "Low")
        case .none: String(localized: "None")
        }
    }

    private var completedText: String { completed ? String(localized: "Yes") : String(localized: "No") }

    func preview(previous: Self?) -> String {
        func row(_ label: String, _ old: String?, _ new: String) -> String {
            let before = old.map { $0 == new ? "" : "\($0) → " } ?? ""
            return "\(label): \(before)\(new)"
        }
        var lines = [row(String(localized: "Title"), previous?.title, title),
                     row(String(localized: "Due"), previous?.dueText, dueText),
                     row(String(localized: "Priority"), previous?.priorityText, priorityText)]
        if let previous { lines.append(row(String(localized: "Completed"), previous.completedText, completedText)) }
        if let notes, notes != previous?.notes {
            lines.append(row(String(localized: "Notes"), previous?.notes, notes))
        }
        return lines.joined(separator: "\n")
    }
}

private nonisolated struct ReminderReview: Equatable, Sendable {
    let listID: String
    let list: String
    let account: String
    let modified: Date?
    let previous: ReminderFields?
    let next: ReminderFields
}

nonisolated enum RemindersWork {
    private static var store: EKEventStore { EventKitAccess.store }

    @concurrent static func list(_ request: DeviceAccess.Request) async -> DeviceAccess.Answer {
        let plan = DeviceAccess.reminderListPlan(request)
        var all = await fetch(store.predicateForIncompleteReminders(withDueDateStarting: plan.dueAfter, ending: plan.dueBefore, calendars: nil))
        if plan.includeCompleted {
            all += await fetch(store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil))
        }
        let matched = all.filter { reminder in
            if let search = plan.search, !DeviceAccess.reminderMatches(title: reminder.title ?? "", notes: reminder.notes, query: search) { return false }
            if let list = plan.list, (reminder.calendar?.title ?? "").caseInsensitiveCompare(list) != .orderedSame { return false }
            if let after = plan.dueAfter, let due = DeviceAccess.reminderDue(reminder.dueDateComponents)?.date, due < after { return false }
            if let before = plan.dueBefore, let due = DeviceAccess.reminderDue(reminder.dueDateComponents)?.date, due > before { return false }
            return true
        }
        let items = matched.prefix(plan.limit).map(wire)
        let lists = store.calendars(for: .reminder).map(\.title)
        return .list("reminders", items, more: matched.count > plan.limit, extra: ["lists": .array(lists.map { JSONValue.string($0) })])
    }

    /// Resolve twice using independent stores: neither the default list nor an existing target can
    /// silently change while the alert is up. Only the second, matching snapshot can be committed.
    private static func resolve(_ request: DeviceAccess.Request, in store: EKEventStore) -> (ReminderReview, EKReminder)? {
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return nil }
        if let due = request.args["due"], !due.isNull, request.date("due") == nil { return nil }
        let reminder: EKReminder
        let list: EKCalendar
        let previous: ReminderFields?
        let next: ReminderFields
        switch request.op {
        case "reminders.create":
            guard let plan = DeviceAccess.reminderCreatePlan(request) else { return nil }
            if let name = plan.list {
                let matches = store.calendars(for: .reminder).filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
                guard matches.count == 1, let match = matches.first else { return nil }
                list = match
            } else {
                guard let target = store.defaultCalendarForNewReminders() else { return nil }
                list = target
            }
            reminder = EKReminder(eventStore: store)
            previous = nil
            next = ReminderFields(title: plan.title, notes: plan.notes,
                                  due: plan.due.map { DeviceAccess.reminderDueComponents($0, hasTime: plan.dueHasTime) },
                                  priority: plan.priority.ekPriority, completed: false)
        case "reminders.update":
            guard let plan = DeviceAccess.reminderUpdatePlan(request),
                  let target = store.calendarItem(withIdentifier: plan.id) as? EKReminder,
                  let calendar = target.calendar else { return nil }
            list = calendar
            reminder = target
            let old = ReminderFields(title: target.title ?? "", notes: target.notes, due: target.dueDateComponents,
                                     priority: Int(target.priority), completed: target.isCompleted)
            previous = old
            next = old.applying(plan)
            guard next != old else { return nil }
        default: return nil
        }
        guard list.allowsContentModifications else { return nil }
        let review = ReminderReview(listID: list.calendarIdentifier, list: list.title, account: list.source?.title ?? "",
                                    modified: previous == nil ? nil : reminder.lastModifiedDate, previous: previous, next: next)
        if previous == nil { reminder.calendar = list }
        return (review, reminder)
    }

    @concurrent fileprivate static func preview(_ request: DeviceAccess.Request) async -> ReminderReview? {
        resolve(request, in: EKEventStore())?.0
    }

    @concurrent fileprivate static func save(_ request: DeviceAccess.Request, approved: ReminderReview) async -> DeviceAccess.Answer {
        let store = EKEventStore()
        guard let (review, reminder) = resolve(request, in: store), review == approved else {
            return .failed("The reminder or list changed. Review it again.")
        }
        let old = review.previous, next = review.next
        if old?.title != next.title { reminder.title = next.title }
        if old?.notes != next.notes { reminder.notes = next.notes }
        if old?.priority != next.priority { reminder.priority = next.priority }
        if old?.due != next.due {
            reminder.dueDateComponents = next.due
            if reminder.startDateComponents == nil { reminder.startDateComponents = next.due }
        }
        if let old, old.completed != next.completed { reminder.isCompleted = next.completed }
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return .failed("Cancelled.") }
        do { try store.save(reminder, commit: true) } catch { return .failed("The reminder couldn’t be saved.") }
        // A write grant isn't a read grant: don't echo existing notes or any other stored details.
        return .done(["reminder": .object(["id": .string(reminder.calendarItemIdentifier)])])
    }

    /// `fetchReminders(matching:)` is completion-based; wrapped in a continuation (EventKit's own async work).
    /// `EKReminder` isn't `Sendable`; reading one on whichever thread EventKit calls back on is fine (its own
    /// contract), so the box just says so to the compiler.
    private static func fetch(_ predicate: NSPredicate) async -> [EKReminder] {
        let box: SendableBox<[EKReminder]> = await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: SendableBox(reminders ?? []))
            }
        }
        return box.value
    }

    private static func wire(_ reminder: EKReminder) -> JSONValue {
        DeviceAccess.reminderWire(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", notes: reminder.notes,
                                  list: reminder.calendar?.title ?? "", due: DeviceAccess.reminderDue(reminder.dueDateComponents),
                                  priority: DeviceAccess.ReminderPriority(ekPriority: Int(reminder.priority)),
                                  completed: reminder.isCompleted, completedAt: reminder.completionDate)
    }
}
