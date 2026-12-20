// [device-access] Only the single contact property picked by the person may leave the device.
import Contacts
import Testing
@testable import InkBot

@MainActor struct DeviceContactPickerTests {
    @Test func onePropertyOnly() throws {
        let contact = try #require(ContactsLookup.selection(key: CNContactEmailAddressesKey, value: "fixture@example.com",
                                                          fields: [.email, .phone]))
        #expect(contact == DeviceAccess.Contact(name: "", emails: [.init(label: "", value: "fixture@example.com")]))
        #expect(ContactsLookup.selection(key: CNContactEmailAddressesKey, value: "fixture@example.com", fields: [.phone]) == nil)
        #expect(ContactsLookup.selection(key: CNContactPhoneNumbersKey, value: "not a phone object", fields: [.phone]) == nil)
        #expect(ContactsLookup.selection(key: CNContactOrganizationNameKey, value: "fixture", fields: [.email]) == nil)
    }

    @Test func missingScopeDoesNotFallBackToAnotherProperty() async {
        let request = DeviceAccess.Request(id: String(repeating: "a", count: 32), op: "contacts.search",
                                           args: ["query": "fixture", "fields": ["phone"]])
        let answer = await ContactsAccess.answer(request, scopes: ["email"])
        #expect(answer.status == .unavailable && answer.result.isEmpty)
    }
}