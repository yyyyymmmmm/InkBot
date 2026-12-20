// [device-access] Reminder plans and local review without touching the user's reminders.

import EventKit
import Foundation
import Testing
@testable import InkBot

@MainActor struct DeviceAccessRemindersTests {
    private let id = String(repeating: "a", count: 32)

    private func request(_ op: String, _ args: [String: JSONValue] = [:]) -> DeviceAccess.Request {
        DeviceAccess.Request(id: id, op: op, args: args)
    }

    @Test func priorityBothWays() {
        #expect(DeviceAccess.ReminderPriority(ekPriority: 1) == .high && DeviceAccess.ReminderPriority(ekPriority: 4) == .high)
        #expect(DeviceAccess.ReminderPriority(ekPriority: 5) == .medium)
        #expect(DeviceAccess.ReminderPriority(ekPriority: 6) == .low && DeviceAccess.ReminderPriority(ekPriority: 9) == .low)
        #expect(DeviceAccess.ReminderPriority(ekPriority: 0) == .none && DeviceAccess.ReminderPriority(ekPriority: 42) == .none)
        #expect(DeviceAccess.ReminderPriority.high.ekPriority == 1 && DeviceAccess.ReminderPriority.medium.ekPriority == 5)
        #expect(DeviceAccess.ReminderPriority.low.ekPriority == 9 && DeviceAccess.ReminderPriority.none.ekPriority == 0)
    }

    @Test func listPlanDefaultsAndClamps() {
        let plan = DeviceAccess.reminderListPlan(request("reminders.list"))
        #expect(plan.search == nil && plan.list == nil && !plan.includeCompleted && plan.limit == 50)
        let clamped = DeviceAccess.reminderListPlan(request("reminders.list", ["limit": 500]))
        #expect(clamped.limit == 100)
        let floor = DeviceAccess.reminderListPlan(request("reminders.list", ["limit": 0]))
        #expect(floor.limit == 1)
        let withRange = DeviceAccess.reminderListPlan(request("reminders.list", ["search": "milk", "include_completed": true,
                                                                                  "due_after": "2026-11-01", "due_before": "2026-11-02"]))
        #expect(withRange.search == "milk" && withRange.includeCompleted && withRange.dueAfter != nil && withRange.dueBefore != nil)
    }

    @Test func createPlanNeedsATitle() {
        #expect(DeviceAccess.reminderCreatePlan(request("reminders.create")) == nil)
        let plan = DeviceAccess.reminderCreatePlan(request("reminders.create", ["title": "Milk", "due": "2026-11-01T09:00", "priority": "high"]))
        #expect(plan?.title == "Milk" && plan?.dueHasTime == true && plan?.priority == .high)
        let noPriority = DeviceAccess.reminderCreatePlan(request("reminders.create", ["title": "Eggs"]))
        #expect(noPriority?.priority == DeviceAccess.ReminderPriority.none, "no “priority” defaults to none, not left unset")
    }

    @Test func updatePlanTellsClearingADueDateFromLeavingItAlone() throws {
        #expect(DeviceAccess.reminderUpdatePlan(request("reminders.update")) == nil, "needs an id")
        let leaveAlone = try #require(DeviceAccess.reminderUpdatePlan(request("reminders.update", ["id": "x", "completed": true])))
        #expect(leaveAlone.due == nil)
        let clear = try #require(DeviceAccess.reminderUpdatePlan(request("reminders.update", ["id": "x", "due": JSONValue.null])))
        #expect(clear.due != nil && clear.due! == nil, "due: null clears it")
        let set = try #require(DeviceAccess.reminderUpdatePlan(request("reminders.update", ["id": "x", "due": "2026-11-01"])))
        #expect(set.due != nil && set.due! != nil)
    }

    @Test func dueRoundTripsThroughDateComponents() throws {
        let zone = try #require(TimeZone(identifier: "America/Chicago"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let withTime = try #require(DeviceAccess.date("2026-11-01 09:30", calendar: calendar))
        let components = DeviceAccess.reminderDueComponents(withTime.date, hasTime: true, calendar: calendar)
        #expect(components.hour == 9 && components.minute == 30)
        let back = try #require(DeviceAccess.reminderDue(components, calendar: calendar))
        #expect(back.hasTime && back.date == withTime.date)

        let dayOnly = try #require(DeviceAccess.date("2026-11-01", calendar: calendar))
        let dayComponents = DeviceAccess.reminderDueComponents(dayOnly.date, hasTime: false, calendar: calendar)
        #expect(dayComponents.hour == nil)
        let backDay = try #require(DeviceAccess.reminderDue(dayComponents, calendar: calendar))
        #expect(!backDay.hasTime)

        #expect(DeviceAccess.reminderDue(nil) == nil)
    }

    @Test func matchesTitleOrNotesCaseInsensitively() {
        #expect(DeviceAccess.reminderMatches(title: "Buy Milk", notes: nil, query: "milk"))
        #expect(DeviceAccess.reminderMatches(title: "Errands", notes: "Pick up Milk", query: "MILK"))
        #expect(!DeviceAccess.reminderMatches(title: "Errands", notes: "Dry cleaning", query: "milk"))
    }

    @Test func wireCarriesOnlyWhatsThere() throws {
        let noDue = DeviceAccess.reminderWire(id: "1", title: "Milk", notes: nil, list: "Home", due: nil, priority: .high, completed: false, completedAt: nil)
        let body = try #require(noDue.object)
        #expect(body["id"] == "1" && body["title"] == "Milk" && body["list"] == "Home" && body["priority"] == "high")
        #expect(body["due"] == nil && body["notes"] == nil && body["completed_at"] == nil)

        let withDay = try #require(DeviceAccess.date("2026-11-01"))
        let dayWire = DeviceAccess.reminderWire(id: "1", title: "Milk", notes: "2%", list: "Home", due: (withDay.date, false),
                                                 priority: .none, completed: true, completedAt: withDay.date)
        let dayBody = try #require(dayWire.object)
        #expect(dayBody["due"] == .string(DeviceAccess.day(withDay.date)))
        #expect(dayBody["notes"] == "2%" && dayBody["completed"] == true && dayBody["completed_at"] != nil)
    }

    @Test func updateReviewShowsTheOldTargetAndEachChangedValue() throws {
        let change = try #require(DeviceAccess.reminderUpdatePlan(request("reminders.update", [
            "id": "fixture", "title": "New title", "notes": "New notes", "due": .null,
            "priority": "high", "completed": true
        ])))
        let old = ReminderFields(title: "Old title", notes: "Old notes", due: DateComponents(year: 2026, month: 11, day: 1),
                                 priority: 5, completed: false)
        let next = old.applying(change)
        #expect(next.due == nil && next.completed && next.priority == 1)
        let preview = next.preview(previous: old)
        for text in ["Old title", "New title", "Old notes", "New notes", String(localized: "No Due Date"),
                     String(localized: "High"), String(localized: "Yes")] {
            #expect(preview.contains(text))
        }
    }

    @Test func completionReviewKeepsExistingFieldsAndNamesItsTarget() throws {
        let change = try #require(DeviceAccess.reminderUpdatePlan(request("reminders.update", ["id": "x", "completed": true])))
        let old = ReminderFields(title: "Review draft", notes: "Unchanged", due: DateComponents(year: 2026, month: 11, day: 1),
                                 priority: 3, completed: false)
        let next = old.applying(change)
        #expect(next.due == old.due && next.notes == old.notes && next.priority == old.priority)
        #expect(next.preview(previous: old).contains(old.title))
    }

    @Test func cancelledReviewCannotApprove() async {
        let review = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await EventKitReview().confirm(title: "Test", message: "Draft", action: "Add")
        }
        let approved = await review.value
        #expect(!approved)
    }

    @Test func missingWriteScopeStopsBeforeAnyLookup() async {
        let answer = await RemindersAccess.answer(request("reminders.update", ["id": "x", "completed": true]), scopes: ["read"])
        #expect(answer.status == .unavailable)
    }
}
