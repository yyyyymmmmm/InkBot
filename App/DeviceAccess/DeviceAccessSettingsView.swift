// [device-access] Agent grants are scoped to a task. System permissions are managed separately.

import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class DeviceAccessSettingsModel {
    /// Email & Text Drafts a bot wrote that wait on this phone, newest first.
    var drafts: [DeviceAccess.Draft] = DraftsStore.waiting
    @ObservationIgnored weak var navigation: UINavigationController?
    @ObservationIgnored private var draftsObserver: NSObjectProtocol?

    init() {
        draftsObserver = NotificationCenter.default.addObserver(forName: DraftsStore.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.drafts = DraftsStore.waiting }
        }
    }

    isolated deinit {
        if let draftsObserver { NotificationCenter.default.removeObserver(draftsObserver) }
    }

    var center: DeviceAccessCenter { .shared }

    func agentName(_ grant: DeviceGrant) -> String {
        let name = center.botName(grant.bot)
        return name.isEmpty ? String(localized: "Agent") : name
    }

    func openDraft(_ id: String) {
        guard let host = FailureAlert.topmost(navigation) else { return }
        Haptics.play(.selection)
        DraftsStore.open(id, from: host)
    }

    func discardDraft(_ id: String) {
        Haptics.play(.selection)
        DraftsStore.discard(id)
    }

    func show<Page: View>(_ title: String, _ page: Page) {
        navigation?.pushViewController(DeviceAccessPageController(model: self, title: title, page: page), animated: true)
    }

    nonisolated static func pane(_ kind: DeviceAccess.Kind) -> PrivacySettingsLink.Pane {
        switch kind {
        case .contacts: .contacts
        case .location: .location
        case .reminders: .reminders
        case .calendar: .calendars
        case .photos: .photos
        default: .privacy
        }
    }
}

class DeviceAccessPageController<Page: View>: UIHostingController<InkBotScaledRoot<Page>> {
    let model: DeviceAccessSettingsModel

    init(model: DeviceAccessSettingsModel, title: String, page: Page) {
        self.model = model
        super.init(rootView: InkBotScaledRoot(page))
        hidesBottomBarWhenPushed = true
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let navigationController { model.navigation = navigationController }
    }
}

final class DeviceAccessSettingsController: DeviceAccessPageController<DeviceAccessSettingsView> {
    init() {
        let model = DeviceAccessSettingsModel()
        super.init(model: model, title: String(localized: "Device Access"), page: DeviceAccessSettingsView(model: model))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

final class DeviceAccessKindController: DeviceAccessPageController<DeviceAccessKindView> {
    init(kind: DeviceAccess.Kind, model: DeviceAccessSettingsModel) {
        super.init(model: model, title: kind.title, page: DeviceAccessKindView(model: model, kind: kind))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private extension DeviceAccess.Kind {
    var accessSummary: String {
        switch self {
        case .photos, .contacts: String(localized: "You Choose")
        case .location: String(localized: "City Only · Once")
        case .drafts: String(localized: "You Send")
        default: String(localized: "Ask When Needed")
        }
    }

    var accessDetails: String {
        switch self {
        case .photos: String(localized: "You choose which photos to share each time. Agents can’t browse your library.")
        case .contacts: String(localized: "You choose which contacts to share each time. Agents can’t browse your address book.")
        case .location: String(localized: "You can share your city once per request. Agents don’t get your precise location.")
        case .drafts: String(localized: "Agents can prepare an email or text. You review it and tap Send yourself.")
        default: String(localized: "When an agent needs access, you can review the request and decide whether to allow it.")
        }
    }
}

struct DeviceAccessSettingsView: View {
    let model: DeviceAccessSettingsModel

    var body: some View {
        let kinds: [DeviceAccess.Kind] = [.calendar, .reminders, .alarms, .drafts, .photos, .contacts, .location]
        let available = kinds.filter(\.available)
        let granted = Set(model.center.grants.map(\.kind))
        let allowed = available.filter { granted.contains($0) }
        List { Group {
            Section {
                if allowed.isEmpty {
                    Text(String(localized: "No agent has access yet."))
                        .foregroundStyle(Color.inkBotLabel2)
                        .inkBotRowPadding(4)
                        .accessibilityIdentifier("device-access.allowed.empty")
                }
                rows(allowed)
            } header: { InkBotSectionLabel { Text(String(localized: "Allowed")) } }

            Section {
                rows(available.filter { !granted.contains($0) })
                SettingsRowLabel(title: String(localized: "Health & Fitness"), systemImage: "heart",
                                 value: String(localized: "Protected · Unavailable"))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("device-access.protected")
            } header: { InkBotSectionLabel { Text(String(localized: "Other Access")) } }

            Section {
                let history = String(localized: "Access History")
                NavRow(title: history, systemImage: "clock.arrow.circlepath") {
                    model.show(history, DeviceAccessRecentView(model: model))
                }
                .accessibilityIdentifier("device-access.recent")
                let manage = String(localized: "Manage Agent Access")
                NavRow(title: manage, systemImage: "person.badge.key",
                       value: model.center.requestsEnabled ? nil : String(localized: "Paused")) {
                    model.show(manage, DeviceAgentAccessView(model: model))
                }
                .accessibilityIdentifier("device-access.manage")
                NavRow(title: String(localized: "System Permissions"), systemImage: "gearshape") {
                    PrivacySettingsLink.open(.privacy)
                }
                .accessibilityIdentifier("device-access.system")
            } header: { InkBotSectionLabel { Text(String(localized: "Privacy")) } }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        .accessibilityIdentifier("device-access.list")
    }

    private func rows(_ kinds: [DeviceAccess.Kind]) -> some View {
        ForEach(kinds, id: \.self) { kind in
            let grants = model.center.grants.filter { $0.kind == kind }
            let agents = Set(grants.map { model.agentName($0) }).sorted()
            NavRow(title: kind.title, systemImage: kind.systemImage,
                   value: agents.isEmpty ? kind.accessSummary : agents.joined(separator: ", ")) {
                model.navigation?.pushViewController(DeviceAccessKindController(kind: kind, model: model), animated: true)
            }
            .accessibilityIdentifier("device-access.kind.\(kind.rawValue)")
        }
    }
}

struct DeviceAccessKindView: View {
    let model: DeviceAccessSettingsModel
    let kind: DeviceAccess.Kind

    var body: some View {
        List { Group {
            Section {
                Text(kind.accessDetails)
                    .fixedSize(horizontal: false, vertical: true)
                    .inkBotRowPadding(4)
                    .accessibilityIdentifier("device-access.\(kind.rawValue).details")
                if DeviceWord.isMac, DeviceAccessSettingsModel.pane(kind) != .privacy {
                    NavRow(title: String(localized: "System Permissions"), systemImage: "gearshape") {
                        PrivacySettingsLink.open(DeviceAccessSettingsModel.pane(kind))
                    }
                }
            }
            let grants = model.center.grants.filter { $0.kind == kind }
            if !grants.isEmpty { DeviceGrantSection(model: model, grants: grants) }
            if kind == .drafts, !model.drafts.isEmpty {
                Section {
                    ForEach(model.drafts) { draft in
                        Button { model.openDraft(draft.id) } label: { DeviceAccessDraftRow(draft: draft) }
                            .springSwipeActions {
                                SwipeCommand(String(localized: "Delete"), "trash", InkBotPalette.actionRed, role: .destructive) { model.discardDraft(draft.id) }
                            }
                            .contextMenu {
                                Button(String(localized: "Open"), systemImage: draft.kind == "text" ? "message" : "envelope") { model.openDraft(draft.id) }
                                Button(String(localized: "Delete"), systemImage: "trash", role: .destructive) { model.discardDraft(draft.id) }
                            }
                            .accessibilityIdentifier("device-access.draft.\(draft.id)")
                    }
                } header: { InkBotSectionLabel { Text(String(localized: "Waiting for You")) } } footer: { InkBotSectionFooter {
                    Text(String(localized: "A draft you don’t send is cleared after a day."))
                } }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        .accessibilityIdentifier("device-access.\(kind.rawValue).list")
    }
}

private struct DeviceAgentAccessView: View {
    let model: DeviceAccessSettingsModel
    @State private var confirming = false

    var body: some View {
        List { Group {
            Section {
                Toggle(isOn: Binding(get: { model.center.requestsEnabled }, set: { model.center.setRequestsEnabled($0) })) {
                    SettingsRowLabel(title: String(localized: "Allow Agent Requests"), systemImage: "hand.raised")
                }
                .accessibilityIdentifier("device-access.requests")
            } footer: { InkBotSectionFooter {
                Text(String(localized: "Pausing requests keeps existing grants and doesn’t change system permissions."))
            } }

            DeviceGrantSection(model: model, grants: model.center.grants)
            if !model.center.grants.isEmpty {
                Section {
                    Button(String(localized: "Revoke All Access"), role: .destructive) { confirming = true }
                        .accessibilityIdentifier("device-access.revoke-all")
                        .confirmationDialog(String(localized: "Revoke access for all agents?"), isPresented: $confirming, titleVisibility: .visible) {
                            Button(String(localized: "Revoke All Access"), role: .destructive) { model.center.revokeAll() }
                            Button(String(localized: "Cancel"), role: .cancel) {}
                        }
                }
            }
            Section {
                let title = String(localized: "Connection Settings")
                NavRow(title: title, systemImage: "network") { model.show(title, DeviceConnectionView()) }
                    .accessibilityIdentifier("device-access.connection")
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        .accessibilityIdentifier("device-access.manage.list")
    }
}

private struct DeviceGrantSection: View {
    let model: DeviceAccessSettingsModel
    let grants: [DeviceGrant]

    var body: some View {
        Section {
            if grants.isEmpty {
                Text(String(localized: "No agent has access yet."))
                    .foregroundStyle(Color.inkBotLabel2)
                    .inkBotRowPadding(4)
            }
            ForEach(grants, id: \.id) { grant in
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(model.agentName(grant))
                    Text([grant.kind.title, grant.provider, grant.op].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                    if !grant.taskID.isEmpty {
                        Text(String(localized: "Task: \(grant.taskID)"))
                            .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    Button(String(localized: "Revoke Access"), role: .destructive) { model.center.revoke(grant) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("device-access.revoke.\(grant.id)")
                }
                .inkBotRowPadding(4)
            }
        } header: { InkBotSectionLabel { Text(String(localized: "Allowed")) } }
    }
}

private struct DeviceConnectionView: View {
    @State private var gateway = String(localized: "Checking…")
    @State private var pushOn = PushRegistrar.shared.active

    var body: some View {
        List { Group {
            Section {
                SettingsRowLabel(title: String(localized: "Gateway"), systemImage: "network", value: gateway)
                SettingsRowLabel(title: String(localized: "Push Registration"), systemImage: "bell",
                                 value: pushOn ? String(localized: "On") : String(localized: "Off"))
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()
        .inkBotSettingsList()
        .accessibilityIdentifier("device-access.connection.list")
        .task {
            pushOn = PushRegistrar.shared.active
            guard let call = PushRegistrar.shared.call else { gateway = String(localized: "Not Signed In"); return }
            let status = await call(PushPolicy.route + "/status", "GET", nil)
            gateway = switch status.status {
            case 200: String(localized: "Connected")
            case 404: String(localized: "Unavailable")
            default: String(localized: "Can’t Check Now")
            }
        }
    }
}

struct DeviceAccessRecentView: View {
    @Bindable var model: DeviceAccessSettingsModel

    var body: some View {
        List { Group {
            if model.center.recent.isEmpty {
                Section {
                    Text(String(localized: "No requests yet."))
                        .foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                        .inkBotRowPadding(4)
                        .accessibilityIdentifier("device-access.recent.empty")
                }
            } else {
                Section {
                    ForEach(model.center.recent) { entry in
                        DeviceAccessRecentRow(entry: entry)
                    }
                } footer: { InkBotSectionFooter {
                    Text(String(localized: "Kept on this \(DeviceWord.name) only: the last 50 requests."))
                } }

                Section {
                    Button(String(localized: "Clear Recent Requests"), role: .destructive) {
                        Haptics.play(.selection)
                        model.center.clearRecent()
                    }
                    .accessibilityIdentifier("device-access.recent.clear")
                }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .inkBotSettingsList()
        .accessibilityIdentifier("device-access.recent.list")
    }
}

private struct DeviceAccessDraftRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let draft: DeviceAccess.Draft

    private var line: String {
        let who = draft.bot.isEmpty ? "Hermes" : draft.bot
        return [who, draft.createdAt.formatted(.relative(presentation: .named))].joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: dp(12)) {
            Image(systemName: draft.kind == "text" ? "message" : "envelope")
                .font(Font.inkBot(.body))
                .foregroundStyle(Color.inkBotTint)
                .frame(width: dp(24)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(String(localized: "To \(draft.to.joined(separator: ", "))"))
                    .foregroundStyle(Color.inkBotLabel)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(draft.subject.flatMap { $0.isEmpty ? nil : $0 } ?? draft.body)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(line).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: dp(44), alignment: .leading)
        .contentShape(Rectangle())
        .inkBotRowPadding(4)
        .accessibilityElement(children: .combine)
    }
}

private struct DeviceAccessRecentRow: View {
    let entry: DeviceAccess.LogEntry

    private var kind: DeviceAccess.Kind? { DeviceAccess.operations[entry.op]?.kind }

    private var outcome: String {
        switch entry.status {
        case "done": entry.count.map { String(localized: "Answered (\($0))") } ?? String(localized: "Answered")
        // Audit 09-13: also the app closed, the device locked, or something this device can't do, not only a switch off.
        case "unavailable": String(localized: "Unavailable")
        case DeviceAccess.LogEntry.undelivered: String(localized: "Answer Not Sent")
        default: String(localized: "Failed")
        }
    }

    private var line: String {
        let bot = entry.bot.isEmpty ? nil : entry.bot
        let what = kind?.title
        let time = entry.date.formatted(Calendar.current.isDateInToday(entry.date) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute())
        return [what, bot, time, outcome].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(entry.summary).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
            Text(line).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .inkBotRowPadding(4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("device-access.recent.\(entry.id)")
    }
}
