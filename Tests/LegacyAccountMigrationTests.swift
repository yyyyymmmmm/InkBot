import Foundation
import Testing
@testable import InkBot

/// Exercise the persisted payload itself. These tests do not touch the device's vault.
@Suite struct LegacyAccountMigrationTests {
    private let oldURL = "https://old.example.com"
    private let newURL = "https://new.example.com"
    private let marker = GatewayRecordFormat.retired.rawValue
    private var oldKey: String { GatewayAddress.accountKey(url: oldURL, username: marker) }
    private var newKey: String { GatewayAddress.accountKey(url: newURL, username: "guest") }
    private var retired: JSONValue {
        .object(["url": .string(oldURL), "username": .string(marker), "engine": .string(marker),
                 marker: ["extension": ["nested": true]], "ssh": ["retired": true]])
    }
    private var valid: JSONValue { ["url": .string(newURL), "username": "guest", "label": "Studio"] }

    private func mixed(current: String) throws -> Data {
        let payload: JSONValue = ["current": .string(current), "accounts": .array([retired, valid])]
        return try payload.encoded()
    }

    @Test func retainsOnlyHermesInTheRosterAndLeavesOtherRowsIntact() throws {
        let data = try mixed(current: newKey)
        var saved = try #require(SavedAccounts.decode(data))
        #expect(saved.accounts.map(\.key) == [newKey])
        #expect(saved.active?.label == "Studio")
        #expect(ShareAccounts.current(in: data)?.key == newKey)
        #expect(saved.account(oldKey) == nil)
        let selected = saved.select(oldKey)
        #expect(!selected)
        saved.update(newKey) { $0.label = "Office" }
        let written = try saved.encoded()
        let rows = try #require(JSONValue.parse(written)["accounts"]?.array)
        #expect(rows.last == retired)
        #expect(SavedAccounts.decode(written)?.active?.label == "Office")
        saved.clearCurrent()
        #expect(saved.active == nil)
        #expect(saved.accounts.isEmpty)
        #expect(!saved.isEmpty)
        let afterLogout = try saved.encoded()
        #expect(try JSONValue.parse(afterLogout)["accounts"]?.array == [retired])
        #expect(ShareAccounts.current(in: afterLogout) == nil)
    }

    @Test func retiredSelectionDoesNotActivateAnotherGatewayOrLoseItsSession() throws {
        let data = try mixed(current: oldKey)
        var saved = try #require(SavedAccounts.decode(data))
        #expect(saved.active == nil)
        #expect(saved.current == nil)
        #expect(saved.accounts.map(\.key) == [newKey])
        #expect(ShareAccounts.current(in: data) == nil)
        let replacement = ShareAccounts.replacingCookies(in: data, account: oldKey, expected: [],
                                                        renewed: [["name": "s", "value": "fresh"]])
        #expect(replacement == nil)
        var pendingLogout = saved
        pendingLogout.clearCurrent()
        #expect(pendingLogout.accounts.map(\.key) == [newKey])
        #expect(pendingLogout.active == nil)
        let remaining = try pendingLogout.encoded()
        #expect(try JSONValue.parse(remaining)["accounts"]?.array == [valid])
        let selected = saved.select(newKey)
        #expect(selected)
        #expect(try ShareAccounts.current(in: saved.encoded())?.key == newKey)
    }

    @Test func unknownEngineAndLegacyMarkersAreNeverResumedAsPasswordAccounts() throws {
        let records: [JSONValue] = [
            ["url": .string(oldURL), "username": .string(marker)],
            ["url": .string(oldURL), "username": "guest", "engine": "retired"],
            .object(["url": .string(oldURL), "username": "guest", marker: ["unknown": true]])
        ]
        for record in records {
            let data = try record.encoded()
            let saved = try #require(SavedAccounts.decode(data))
            #expect(saved.accounts.isEmpty)
            #expect(!saved.isEmpty)
            #expect(saved.active == nil)
            #expect(ShareAccounts.current(in: data) == nil)
            #expect(try JSONValue.parse(saved.encoded())["accounts"]?.array == [record])
        }
    }

    @Test func legitimateNewHermesUserCanHaveTheFormerReservedName() throws {
        let user = StoredAccount(url: newURL, username: marker)
        var saved = SavedAccounts()
        saved.save(user)
        let data = try saved.encoded()
        #expect(SavedAccounts.decode(data)?.active == user)
        #expect(ShareAccounts.current(in: data)?.key == user.key)
    }

    @Test func bareHermesRecordStillMigratesWithoutItsOldPassword() throws {
        let raw: JSONValue = ["url": .string(newURL), "username": "guest", "password": "obsolete"]
        let saved = try #require(SavedAccounts.decode(raw.encoded()))
        #expect(saved.active?.key == newKey)
        let written = try saved.encoded()
        #expect(try JSONValue.parse(written)["accounts"]?[0]?["password"] == nil)
    }
}
