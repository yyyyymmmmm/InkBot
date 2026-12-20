// [device-access] Settings › Device Access rules (HermesKit/Device/DeviceAccess.swift): what is shared and how it goes
// to the add-on, reading the requests bots sent, this phone's own check of each one, and what is posted back.

import Foundation
import Testing
@testable import InkBot

@MainActor struct DeviceAccessTests {
    private let id = String(repeating: "a", count: 32)

    private func request(_ op: String, _ args: [String: JSONValue] = [:]) -> DeviceAccess.Request {
        DeviceAccess.Request(id: id, op: op, args: args)
    }

    @Test func nothingIsSharedAtFirstAndSwitchesSaveAndSayEveryDetail() throws {
        let defaults = try #require(UserDefaults(suiteName: "device-access-\(UUID().uuidString)"))
        #expect(DeviceAccess.Settings.load(defaults) == DeviceAccess.Settings())
        #expect(!DeviceAccess.Settings.load(defaults).sharesAnything)
        var settings = DeviceAccess.Settings()
        settings.contacts = [.phone, .email]
        settings.set(.reminders, "read", on: true)
        settings.save(defaults)
        #expect(DeviceAccess.Settings.load(defaults) == settings)
        let contacts = try #require(settings.wire["contacts"] as? [String: Bool])
        #expect(contacts == ["phone": true, "email": true, "birthday": false, "address": false])
        #expect(settings.wire["reminders"] as? [String: Bool] == ["read": true, "write": false])
        #expect(settings.wire["health"] as? [String: Bool] == ["steps": false, "sleep": false, "workouts": false, "heart": false])
        #expect(settings.summary(.contacts) == [String(localized: "Phone"), String(localized: "Email")].joined(separator: ", ") && settings.summary(.reminders) == String(localized: "See") && settings.summary(.photos) == String(localized: "Off"))
        #expect(settings.rowSummary == String(localized: "\(2) On"))
    }

    @Test func build550sContactsStillLoad() throws {
        let defaults = try #require(UserDefaults(suiteName: "device-access-\(UUID().uuidString)"))
        defaults.set(Data(#"{"contacts":["phone","ssn"]}"#.utf8), forKey: DeviceAccess.Settings.key)
        let settings = DeviceAccess.Settings.load(defaults)
        #expect(settings.contacts == [.phone] && settings.shares(.contacts) && !settings.shares(.location))
    }

    @Test func locationIsOneLevelAndWhileLockedNeedsOne() {
        var settings = DeviceAccess.Settings()
        settings.set(.location, "locked", on: true)
        #expect(!settings.shares(.location) && settings.scopes(.location).isEmpty, "While Locked alone shares nothing")
        settings.set(.location, "city", on: true)
        settings.set(.location, "locked", on: true)
        settings.set(.location, "exact", on: true)
        #expect(settings.precision == "exact" && settings.scopes(.location) == ["exact", "locked"])
        #expect(settings.wire["location"] as? [String: Bool] == ["city": true, "address": true, "exact": true, "locked": true],
                "the add-on hears exact as city, address and exact")
        #expect(settings.summary(.location) == String(localized: "\(String(localized: "Exact")), While Locked"))
        settings.set(.location, "exact", on: false)
        #expect(settings.precision == nil && !settings.shares(.location) && !settings.has(.location, "locked"))
    }

    @Test func requestsAreReadAndBadOnesDropped() {
        let body: [String: Any] = ["requests": [
            ["id": id, "op": "contacts.search", "profile": "otto", "args": ["query": "  Ann  ", "fields": ["phone", "ssn"]]],
            ["id": "../x", "op": "contacts.search", "args": ["query": "Ann"]],
            ["id": String(repeating: "b", count: 32), "op": "photos.list", "args": [:]],
            ["id": String(repeating: "c", count: 32), "op": "calendar.list", "args": ["start": "2026-11-01", "limit": 5]],
        ]]
        let requests = DeviceAccess.requests(body)
        #expect(requests.count == 3)
        #expect(requests[0].op == "contacts.search" && requests[0].bot == "otto" && requests[0].string("query") == "Ann")
        #expect(requests[0].strings("fields") == ["phone", "ssn"] && requests[0].kind == .contacts)
        #expect(requests[1].op == "photos.list" && requests[1].kind == nil)
        #expect(requests[2].int("limit") == 5 && requests[2].hasTime("start") == false && requests[2].date("start") != nil)
    }

    @Test func recipientMetadataComesOnlyFromTheEnvelope() throws {
        var item: [String: Any] = ["id": id, "op": "reminders.list", "profile": "otto",
                                   "args": ["provider": "other", "task_id": "other", "taskID": "other"]]
        let legacy = try #require(DeviceAccess.requests(["requests": [item]]).first)
        let once = try #require(DeviceGrant.candidate(legacy, owner: "gateway"))
        #expect(once.provider.isEmpty && once.taskID.isEmpty)
        #expect(!once.canRemember && !once.matches(once))
        item["provider"] = "service"
        item["task_id"] = "job"
        let trusted = try #require(DeviceAccess.requests(["requests": [item]]).first)
        #expect(trusted.provider == "service" && trusted.taskID == "job")
        item["task_id"] = 123
        #expect(DeviceAccess.requests(["requests": [item]]).isEmpty)
    }

    private func grant(_ op: String, _ args: [String: JSONValue] = [:], task: String = "") -> DeviceGrant? {
        DeviceGrant.candidate(.init(id: id, op: op, args: args, bot: "otto", provider: "service", taskID: task),
                              owner: "gateway")
    }

    @Test func grantsBindTheWholeRecipientAndReadScope() throws {
        let saved = try #require(grant("reminders.list"))
        let decoded = try JSONDecoder().decode(DeviceGrant.self, from: JSONEncoder().encode(saved))
        let next = try #require(grant("reminders.list"))
        #expect(decoded.id != next.id && decoded.matches(next))
        let keys: [WritableKeyPath<DeviceGrant, String>] = [\.owner, \.bot, \.provider, \.taskID, \.op]
        for key in keys {
            var changed = next
            changed[keyPath: key] = "different"
            #expect(!saved.matches(changed))
        }
        var broader = next
        broader.scopes.insert("write")
        #expect(!broader.canRemember && !saved.matches(broader))
        #expect(grant("calendar.list")?.canRemember == true)
        if DeviceAccess.Kind.alarms.available { #expect(grant("alarms.list")?.canRemember == true) }
        for op in DeviceAccess.changingOps { #expect(grant(op, ["kind": "email"])?.canRemember != true) }
    }

    @Test func taskGrantsCannotReuseChatOrExpandTheirReadWindow() throws {
        let task = try #require(grant("reminders.list", task: "job"))
        let chat = try #require(grant("reminders.list"))
        #expect(task.canRemember && !task.matches(chat))
        #expect(grant("reminders.list", ["include_completed": true], task: "job") == nil)
        #expect(grant("reminders.create", task: "job") == nil)
        #expect(grant("alarms.list", task: "job") == nil)
        #expect(grant("calendar.list", task: "job") == nil, "The handler defaults to a week")
        let day = try #require(Calendar.current.dateInterval(of: .day, for: .now))
        var args: [String: JSONValue] = ["start": .string(DeviceAccess.stamp(day.start)),
                                         "end": .string(DeviceAccess.stamp(day.end))]
        #expect(grant("calendar.list", args, task: "job")?.canRemember == true)
        args["end"] = .string(DeviceAccess.stamp(day.end.addingTimeInterval(1)))
        #expect(grant("calendar.list", args, task: "job") == nil)
    }

    @Test func oneTimeScopesAreNarrowerThanLegacySwitches() {
        let settings = DeviceGrant.capabilities
        #expect(settings.contacts == [.phone, .email] && settings.scopes(.location) == ["city"])
        for op in ["health.summary", "motion.activity", "music.now", "music.control", "unknown"] {
            #expect(grant(op) == nil)
        }
        #expect(grant("contacts.search", ["fields": ["birthday"]]) == nil)
        #expect(grant("contacts.search", ["fields": ["phone"]])?.scopes == ["phone"])
        #expect(grant("location.get", ["locked": true]) == nil)
        #expect(grant("location.get", ["precision": "exact"]) == nil)
        #expect(grant("location.get")?.scopes == ["city"])
        #expect(grant("photos.search")?.scopes == ["find"])
        #expect(grant("photos.get")?.scopes == ["send"])
        #expect(grant("drafts.create", ["kind": "email"])?.scopes == ["email"])
    }

    @Test func thisPhoneChecksEveryRequestAgainstItsSwitches() {
        var settings = DeviceAccess.Settings()
        let lookup = request("contacts.search", ["query": "Ann", "fields": ["phone", "birthday"]])
        #expect(DeviceAccess.check(lookup, settings: settings) == .answer(.unavailable(DeviceAccess.offWords(.contacts))))
        settings.contacts = [.phone, .email]
        #expect(DeviceAccess.check(lookup, settings: settings) == .run(.contacts, scopes: ["phone", "email"]))
        #expect(DeviceAccess.contactsPlan(lookup, shared: ["phone", "email"])?.fields == [.phone])
        #expect(DeviceAccess.contactsPlan(request("contacts.search", ["query": "Ann", "fields": ["birthday"]]), shared: ["email"])?.fields == [.email],
                "none of the asked details is shared: the shared ones")
        #expect(DeviceAccess.contactsPlan(request("contacts.search"), shared: ["email"]) == nil)

        settings.set(.reminders, "read", on: true)
        #expect(DeviceAccess.check(request("reminders.list"), settings: settings) == .run(.reminders, scopes: ["read"]))
        #expect(DeviceAccess.check(request("reminders.create", ["title": "Milk"]), settings: settings)
                == .answer(.unavailable(DeviceAccess.scopeOffWords(.reminders, ["write"]))))
        #expect(DeviceAccess.check(request("photos.list"), settings: settings) == .answer(.unavailable(DeviceAccess.unknownWords)))
    }

    /// Audit 09-12: what bots hear names this device and this app, never "this phone" on a Mac or iPad.
    @Test func botWordsNameThisDevice() {
        #expect(DeviceAccess.offWords(.contacts) == "\(DeviceAccess.Kind.contacts.title) sharing is off on this \(DeviceWord.name).")
        #expect(DeviceAccess.notAllowedWords(.photos).hasPrefix(AppIdentity.current.displayName + " isn’t allowed"))
        #expect(DeviceAccess.scopeOffWords(.reminders, ["write"]).hasSuffix("is off on this \(DeviceWord.name)."))
    }

    /// Audit 09-14: the request explains what is shared or changed for each operation.
    @Test func consentSaysWhichWayThingsGo() {
        #expect(DeviceGrantPrompt.disclosure("contacts.search") == String(localized: "Share only the contact details you select."))
        #expect(DeviceGrantPrompt.disclosure("drafts.create") == String(localized: "Review the draft before sending and share its status."))
        for op in ["alarms.set", "alarms.timer"] {
            #expect(DeviceGrantPrompt.disclosure(op) == String(localized: "Set an alarm or timer and share the result."))
        }
    }

    /// Audit 09-8 and 09-9: a wake-up's requests fit its background time; a late one that changes something may
    /// still have happened.
    @Test func backgroundTimeIsShared() {
        #expect(DeviceAccess.requestSeconds(left: 26, each: 20) == 20)
        #expect(DeviceAccess.requestSeconds(left: 10, each: 20) == 7)
        #expect(DeviceAccess.requestSeconds(left: 4, each: 20) == nil)
        #expect(DeviceAccess.tooLongWords("reminders.create").contains("check before asking again"))
        #expect(!DeviceAccess.tooLongWords("reminders.list").contains("check before"))
    }

    @Test func queriesAreEmailPhoneOrName() {
        #expect(DeviceAccess.kind(of: "ann@example.com") == .email)
        #expect(DeviceAccess.kind(of: "+1 (555) 010-2000") == .phone)
        #expect(DeviceAccess.kind(of: "555") == .name)
        #expect(DeviceAccess.kind(of: "Ann Lee") == .name)
    }

    @Test func answersCarryOnlyWhatWasFound() throws {
        var person = DeviceAccess.Contact(name: "Ann Lee", organization: "Acme")
        person.phones = [.init(label: "mobile", value: "+1 555")]
        let answer = DeviceAccess.Answer.contacts([person], more: true)
        #expect(answer.count == 1)
        let body = answer.body
        #expect(body["status"] as? String == "done")
        let result = try #require(body["result"] as? [String: Any])
        #expect(result["count"] as? Int == 1 && result["more"] as? Bool == true)
        let first = try #require((result["contacts"] as? [[String: Any]])?.first)
        #expect(first["name"] as? String == "Ann Lee" && first["organization"] as? String == "Acme")
        #expect(first["emails"] == nil && first["birthday"] == nil)
        #expect((first["phones"] as? [[String: String]]) == [["label": "mobile", "value": "+1 555"]])
        #expect(JSONSerialization.isValidJSONObject(body))
    }

    @Test func datesBothWays() throws {
        let zone = try #require(TimeZone(identifier: "America/Chicago"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = try #require(DeviceAccess.date("2026-11-01", calendar: calendar))
        #expect(!day.hasTime && DeviceAccess.stamp(day.date, zone: zone) == "2026-11-01T00:00:00-05:00")
        let local = try #require(DeviceAccess.date("2026-11-01 09:30", calendar: calendar))
        #expect(local.hasTime && DeviceAccess.stamp(local.date, zone: zone) == "2026-11-01T09:30:00-06:00")
        let utc = try #require(DeviceAccess.date("2026-11-01T15:00:00Z", calendar: calendar))
        #expect(DeviceAccess.day(utc.date, zone: zone) == "2026-11-01")
        #expect(DeviceAccess.date("2026-02-30", calendar: calendar) == nil && DeviceAccess.date("tomorrow", calendar: calendar) == nil)
    }

    @Test func recentRequestsSayWhatWasAskedInAFewWords() {
        #expect(DeviceAccess.describe(request("contacts.search", ["query": "Ann"])) == String(localized: "Look up “\("Ann")”"))
        let city = String(localized: "City")
        #expect(DeviceAccess.describe(request("location.get", ["precision": "city"])) == String(localized: "Location (\(city))"))
        #expect(DeviceAccess.describe(request("alarms.timer", ["seconds": 600])) == String(localized: "Timer \(10) min"))
        #expect(DeviceAccess.describe(request("drafts.create", ["kind": "text", "to": ["Ann"]])) == String(localized: "Text draft to \("Ann")"))
        #expect(DeviceAccess.describe(request("photos.list")) == "photos.list")
    }

    @Test func birthdaysWithAndWithoutAYear() {
        #expect(DeviceAccess.birthday(DateComponents(year: 1990, month: 5, day: 12)) == "1990-05-12")
        #expect(DeviceAccess.birthday(DateComponents(month: 5, day: 12)) == "--05-12")
        #expect(DeviceAccess.birthday(nil) == nil)
    }

    @Test func theAddOnSaysWhetherItTakesDeviceAccess() {
        #expect(DeviceAccess.supported(["deviceAccess": true]) && !DeviceAccess.supportsKinds(["deviceAccess": true]))
        #expect(DeviceAccess.supportsKinds(["deviceAccess": true, "deviceAccessKinds": true]))
        #expect(!DeviceAccess.supported(["namedSites": true]))
        #expect(DeviceAccess.route("X-1") == "/api/plugins/inkbot-bridge/device-access/X-1")
    }

    @Test func everyRequestHasAKindAndEveryKindItsSwitches() {
        for (op, rule) in DeviceAccess.operations {
            #expect(op.hasPrefix(rule.kind.rawValue + "."), "\(op)")
            #expect(rule.any.isSubset(of: Set(rule.kind.scopes.map(\.key))), "\(op)")
        }
        for kind in DeviceAccess.Kind.allCases {
            #expect(DeviceAccess.operations.values.contains { $0.kind == kind }, "\(kind) has requests")
        }
    }
}
