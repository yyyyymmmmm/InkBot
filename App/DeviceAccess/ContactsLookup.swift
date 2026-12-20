// [device-access] Let ContactsUI search locally. Only the tapped property crosses the picker boundary.
import Contacts
import ContactsUI

@MainActor final class ContactsLookup: DeviceSelection, CNContactPickerDelegate {
    private let fields: Set<DeviceAccess.ContactField>

    init(fields: Set<DeviceAccess.ContactField>) { self.fields = fields }

    func pick() async -> DeviceAccess.Answer {
        let picker = CNContactPickerViewController()
        picker.delegate = self
        picker.displayedPropertyKeys = fields.map { field in
            switch field {
            case .phone: CNContactPhoneNumbersKey
            case .email: CNContactEmailAddressesKey
            case .address: CNContactPostalAddressesKey
            case .birthday: CNContactBirthdayKey
            }
        }
        picker.predicateForSelectionOfContact = NSPredicate(value: false)
        return await present(picker)
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
        finish(.unavailable("No contact detail selected."))
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect property: CNContactProperty) {
        guard let contact = Self.selection(key: property.key, value: property.value, fields: fields) else {
            finish(.unavailable("That contact detail isn’t shared."))
            return
        }
        finish(.contacts([contact], more: false))
    }

    // Don't read the parent contact, even for a name. Custom labels can also contain private information.
    static func selection(key: String, value: Any?, fields: Set<DeviceAccess.ContactField>) -> DeviceAccess.Contact? {
        var out = DeviceAccess.Contact(name: "")
        switch key {
        case CNContactPhoneNumbersKey where fields.contains(.phone):
            guard let number = (value as? CNPhoneNumber)?.stringValue, !number.isEmpty else { return nil }
            out.phones = [.init(label: "", value: number)]
        case CNContactEmailAddressesKey where fields.contains(.email):
            guard let email = value as? String, !email.isEmpty else { return nil }
            out.emails = [.init(label: "", value: email)]
        case CNContactBirthdayKey where fields.contains(.birthday):
            guard let birthday = DeviceAccess.birthday(value as? DateComponents) else { return nil }
            out.birthday = birthday
        case CNContactPostalAddressesKey where fields.contains(.address):
            guard let address = value as? CNPostalAddress else { return nil }
            let text = CNPostalAddressFormatter.string(from: address, style: .mailingAddress)
                .split(whereSeparator: \.isNewline).joined(separator: ", ")
            guard !text.isEmpty else { return nil }
            out.addresses = [.init(label: "", value: text)]
        default: return nil
        }
        return out
    }
}