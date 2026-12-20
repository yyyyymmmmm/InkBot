// [device-access] The bridge learns what it can ask for, not what it has permission to read.
import Foundation

nonisolated struct DeviceGrant: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var owner: String
    var kind: DeviceAccess.Kind
    var bot: String
    var provider: String
    var taskID: String
    var op: String
    var scopes: Set<String>

    static let capabilities: DeviceAccess.Settings = {
        var settings = DeviceAccess.Settings()
        settings.contacts = [.phone, .email]
        settings.set(.location, "city", on: true)
        settings.set(.calendar, ["read", "write"], on: true)
        settings.set(.reminders, ["read", "write"], on: true)
        settings.set(.photos, ["find", "send"], on: true)
        settings.set(.drafts, "email", on: true)
        #if !targetEnvironment(macCatalyst)
        settings.set(.drafts, "text", on: true)
        settings.set(.alarms, "set", on: true)
        #endif
        return settings
    }()

    static func candidate(_ request: DeviceAccess.Request, owner: String) -> DeviceGrant? {
        guard let rule = DeviceAccess.operations[request.op], rule.kind.available,
              request.taskID.isEmpty || allowsTask(request) else { return nil }
        var scopes = capabilities.scopes(rule.kind).intersection(rule.any)
        switch request.op {
        case "contacts.search":
            if let fields = request.args["fields"] {
                guard let asked = fields.array else { return nil }
                if !asked.isEmpty { scopes.formIntersection(request.strings("fields")) }
            }
        case "location.get":
            guard request.args["locked"] == nil || request.bool("locked") == false,
                  request.args["precision"] == nil || request.string("precision") == "city" else { return nil }
        case "drafts.create":
            guard let kind = request.string("kind"), scopes.contains(kind) else { return nil }
            scopes = [kind]
        case "calendar.list", "calendar.create", "reminders.list", "reminders.create", "reminders.update",
             "alarms.list", "alarms.set", "alarms.timer", "alarms.cancel", "photos.search", "photos.get":
            break
        default: return nil
        }
        guard !scopes.isEmpty else { return nil }
        return DeviceGrant(owner: owner, kind: rule.kind, bot: request.bot, provider: request.provider,
                           taskID: request.taskID, op: request.op, scopes: scopes)
    }

    // Check the actual query on every invocation, not just when the task is first approved.
    private static func allowsTask(_ request: DeviceAccess.Request) -> Bool {
        switch request.op {
        case "calendar.list":
            let now = Date.now
            guard let today = Calendar.current.dateInterval(of: .day, for: now),
                  request.args["start"] == nil || request.date("start") != nil,
                  let end = request.date("end") else { return false }
            let start = request.date("start") ?? now
            return start >= today.start && end > start && end <= today.end
        case "reminders.list":
            return request.args["include_completed"] == nil || request.bool("include_completed") == false
        default: return false
        }
    }

    var canRemember: Bool {
        guard [owner, bot, provider].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              kind.available else { return false }
        switch (kind, op) {
        case (.calendar, "calendar.list"), (.reminders, "reminders.list"): return scopes == ["read"]
        // AlarmKit uses the same handler switch for reads and writes. Only the list operation can match.
        case (.alarms, "alarms.list"): return taskID.isEmpty && scopes == ["set"]
        default: return false
        }
    }

    func matches(_ other: DeviceGrant) -> Bool {
        canRemember && other.canRemember && owner == other.owner && kind == other.kind && bot == other.bot
            && provider == other.provider && taskID == other.taskID && op == other.op && scopes == other.scopes
    }
}
