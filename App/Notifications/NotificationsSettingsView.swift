// System alerts and in-app feedback share one page. Sound, haptics and Live Activities work independently.

import Observation
import SwiftUI
import UIKit
import UserNotifications

@MainActor @Observable
final class NotificationsSettingsModel {
    var prefs = NotificationPrefs.load()
    var banners = NotificationPrefs.banners()
    var bannerSound = NotificationPrefs.bannerSound()
    /// [live] Show Progress on Lock Screen; offered only in a build with the widget extension.
    var liveActivities = LiveActivityCenter.isOn
    var groupLiveActivities = LiveActivityCenter.isGrouped
    let liveOffered = LiveActivityCenter.shared.isOffered
    var status: UNAuthorizationStatus = .notDetermined
    var plugin = PushRegistrar.shared.lastPluginState
    var registered = PushRegistrar.shared.active
    var testNote: String?
    var sendingTest = false
    var unopened = 0
    @ObservationIgnored weak var app: AppModel?

    init(app: AppModel?) { self.app = app }

    var canPush: Bool { PushRegistrar.available }
    var denied: Bool { status == .denied }
    var systemAlertsEnabled: Bool { prefs.enabled && !denied && status != .notDetermined }
    var testBlocker: String? { NotificationPrefs.testBlocker(denied: denied, prefs: prefs) }
    /// Sessions › Show › Outside Chats is on: its alerts get their own switch (prefs.kinds["outside"], on unless turned off).
    var outsideShown: Bool { app?.sessionStore?.showOutsideChats == true }

    func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        prefs = NotificationPrefs.load()
        banners = NotificationPrefs.banners()
        bannerSound = NotificationPrefs.bannerSound()
        liveActivities = LiveActivityCenter.isOn
        groupLiveActivities = LiveActivityCenter.isGrouped
        registered = PushRegistrar.shared.active
        let counts = PushAlertDiagnostics.counts()
        unopened = Int((counts["noKey"] ?? 0) + (counts["unreadable"] ?? 0) + (counts["locked"] ?? 0) + (counts["expired"] ?? 0))
        if canPush, app?.account != nil {
            plugin = await PushRegistrar.shared.pluginState().state
            registered = PushRegistrar.shared.active
        }
    }

    func setEnabled(_ on: Bool) {
        Haptics.play(.selection)
        testNote = nil
        prefs.enabled = on
        prefs.save()
        if !on { ReplyPeek.shared.dismiss(up: true) }
        Task { @MainActor in
            if on, status == .notDetermined { _ = await AppModel.requestPermission() }
            else { PushRegistrar.shared.sync() }
            app?.refreshBadge()
            await refresh()
        }
    }

    func setKind(_ kind: String, _ on: Bool) {
        Haptics.play(.selection)
        testNote = nil
        prefs.kinds[kind] = on
        prefs.save()
        if kind == "turnDone", !on { ReplyPeek.shared.dismiss(up: true) }
        PushRegistrar.shared.sync()
    }

    func setPreviews(_ on: Bool) {
        Haptics.play(.selection)
        prefs.previews = on
        prefs.save()
        if !on { ReplyPeek.shared.dismiss(up: true) }
        PushRegistrar.shared.sync()
    }

    func setBanners(_ on: Bool) {
        Haptics.play(.selection)
        banners = on
        NotificationPrefs.setBanners(on)
        if !on { ReplyPeek.shared.dismiss(up: true) }
    }

    func setBannerSound(_ on: Bool) {
        Haptics.play(.selection)
        bannerSound = on
        NotificationPrefs.setBannerSound(on)
    }

    func setLiveActivities(_ on: Bool) {
        Haptics.play(.selection)
        liveActivities = on
        LiveActivityCenter.shared.setOn(on)
    }

    func setGroupLiveActivities(_ on: Bool) {
        Haptics.play(.selection)
        groupLiveActivities = on
        LiveActivityCenter.shared.setGrouped(on)
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func sendTest() {
        guard !sendingTest, testBlocker == nil else { return }
        sendingTest = true
        testNote = nil
        Haptics.play(.light)
        Task { @MainActor in
            defer { sendingTest = false }
            if status == .notDetermined { _ = await AppModel.requestPermission(); await refresh() }
            guard testBlocker == nil else { return }
            let ok = await NotificationHub.shared.post(kind: "test", session: "", title: AppIdentity.current.displayName,
                                                       about: String(localized: "Notifications are working."))
            if !ok { Haptics.play(.error) }   // a sent one shows itself
            testNote = ok ? String(localized: "Test sent. If nothing appears, check Focus or Do Not Disturb.") : String(localized: "Couldn’t send a test notification.")
        }
    }

    var pushTitle: String {
        guard canPush else { return String(localized: "Unavailable") }
        switch plugin {
        case .ready: return registered ? String(localized: "On") : String(localized: "Ready")
        case .missing, .outdated: return String(localized: "Unavailable")
        case .unknown: return String(localized: "Can’t Check Now")
        }
    }

    var pushFooter: String? {
        guard canPush else { return nil }
        switch plugin {
        case .ready: return nil
        case .missing, .outdated: return String(localized: "Only While the App Runs")
        case .unknown: return String(localized: "Couldn’t reach your gateway’s notification add-on. Alerts still come while the app runs.")
        }
    }

}

final class NotificationsSettingsController: UIHostingController<InkBotScaledRoot<NotificationsSettingsView>> {
    let model: NotificationsSettingsModel

    init(app: AppModel?, reveal: String? = nil) {
        let model = NotificationsSettingsModel(app: app)
        self.model = model
        super.init(rootView: InkBotScaledRoot(NotificationsSettingsView(model: model, reveal: reveal)))
        title = String(localized: "Notifications & Sounds")
        navigationItem.largeTitleDisplayMode = .never
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var observer: NSObjectProtocol?
    private var registeredObserver: NSObjectProtocol?

    private func removeObservers() {
        for o in [observer, registeredObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(o) }
        observer = nil
        registeredObserver = nil
    }

    isolated deinit { removeObservers() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        removeObservers()
        Task { await model.refresh() }
        // Back from iOS Settings: what it allows may have changed.
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.model.refresh() } }
        }
        registeredObserver = NotificationCenter.default.addObserver(forName: PushRegistrar.didRegister, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.model.refresh() } }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        removeObservers()
    }
}

struct NotificationsSettingsView: View {
    @Bindable var model: NotificationsSettingsModel
    @AppStorage(CompletionCue.key) private var completionSound = true

    var reveal: String?
    @State private var revealed: String?

    var body: some View {
        ScrollViewReader { proxy in
            List { Group {
                permission
                if model.systemAlertsEnabled {
                    kinds
                }
                feedback
                otherChats
                liveProgress
                if model.systemAlertsEnabled {
                    delivery
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .inkBotSettingsList()
            .accessibilityIdentifier("notifications.list")
            .task(id: reveal) {
                guard var row = reveal else { return }
                if row == SoundsHapticsRows.sound && !CompletionCue.isOn { row = SoundsHapticsRows.completionSound }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                InkBotMotion.withAnimation { proxy.scrollTo(row, anchor: .center) }
                revealed = row
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }

    private var permission: some View {
        Section {
            if model.denied {
                Text("Notifications are off for \(AppIdentity.current.displayName) in \(DeviceWord.settingsApp)")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("notifications.ios-off")
                Button("Open \(DeviceWord.settingsApp)") { model.openSettings() }
                    .accessibilityIdentifier("notifications.open-settings")
            } else if model.status == .notDetermined {
                Button("Allow Notifications") { model.setEnabled(true) }
                    .accessibilityIdentifier("notifications.allow")
            } else {
                SwitchRow(title: String(localized: "Enable Notifications"),
                          isOn: Binding(get: { model.prefs.enabled }, set: { model.setEnabled($0) }), disabled: false)
                    .accessibilityIdentifier("notifications.enabled")
            }
            // The in-app reply banner also respects this setting without system permission.
            if model.systemAlertsEnabled || (model.prefs.allows("turnDone") && model.banners) {
                Toggle("Show Previews", isOn: Binding(get: { model.prefs.previews }, set: { model.setPreviews($0) }))
                    .accessibilityIdentifier("notifications.previews")
            }
        } footer: {
            if model.systemAlertsEnabled && !model.prefs.previews {
                InkBotSectionFooter { Text("Off, alerts only say who needs you.") }
            }
        }
    }

    private var kinds: some View {
        ForEach(NotificationPrefs.Group.allCases, id: \.self) { group in
            Section {
                ForEach(group.kinds, id: \.self) { kind in
                    Toggle(NotificationPrefs.label(kind), isOn: Binding(
                        get: { model.prefs.allows(kind) }, set: { model.setKind(kind, $0) }))
                        .accessibilityHint(NotificationPrefs.detail(kind))
                        .help(NotificationPrefs.detail(kind))
                        .accessibilityIdentifier("notifications.kind.\(kind)")
                }
                if group == .other && model.outsideShown {
                    Toggle("Outside Chats", isOn: Binding(
                        get: { model.prefs.allows("outside") }, set: { model.setKind("outside", $0) }))
                        .accessibilityIdentifier("notifications.outside")
                }
            } header: {
                InkBotSectionTitle(group.title)
            } footer: {
                if group == .other && model.outsideShown {
                    InkBotSectionFooter { Text("Replies and approvals in Telegram, Discord and other apps.") }
                }
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        if SettingsHooks.completionCueWired || SettingsSearch.hasHaptics {
            Section {
                SoundsHapticsRowsContent(revealed: revealed, showsIcons: false)
            } header: {
                InkBotSectionTitle(String(localized: "In the App"))
            }
        }
    }

    @ViewBuilder private var otherChats: some View {
        if model.prefs.allows("turnDone") {
            Section {
                Toggle("Reply Banners", isOn: Binding(get: { model.banners }, set: { model.setBanners($0) }))
                    .accessibilityHint("Show a banner when a reply arrives in another chat.")
                    .help("Show a banner when a reply arrives in another chat.")
                    .accessibilityIdentifier("notifications.banners")
                if model.banners && SettingsHooks.completionCueWired && completionSound {
                    Toggle("Sound for Reply Banners", isOn: Binding(get: { model.bannerSound }, set: { model.setBannerSound($0) }))
                        .accessibilityIdentifier("notifications.banner-sound")
                }
            } header: {
                InkBotSectionTitle(String(localized: "Other Chats While Using InkBot"))
            } footer: {
                if !model.banners {
                    InkBotSectionFooter {
                        Text("Replies in other chats stay silent while you’re in the app. Approvals and questions use their own settings.")
                    }
                } else if SettingsHooks.completionCueWired && !completionSound {
                    InkBotSectionFooter {
                        Text("Reply banners are silent. Turn on Completion Sound to enable sound for banners.")
                    }
                }
            }
        }
    }

    @ViewBuilder private var liveProgress: some View {
        if model.liveOffered {
            Section {
                Toggle(SettingsSearch.liveActivitiesLabel, isOn: Binding(get: { model.liveActivities }, set: { model.setLiveActivities($0) }))
                    .accessibilityIdentifier("notifications.live-activities")
                if model.liveActivities {
                    Toggle(SettingsSearch.groupLiveActivitiesLabel, isOn: Binding(get: { model.groupLiveActivities }, set: { model.setGroupLiveActivities($0) }))
                        .accessibilityIdentifier("notifications.live-activities-group")
                }
            } footer: {
                if model.liveActivities {
                    InkBotSectionFooter {
                        Text(LiveActivityWords.footer(island: UIDevice.current.userInterfaceIdiom == .phone,
                                                      grouped: model.groupLiveActivities))
                    }
                }
            }
        }
    }

    private var delivery: some View {
        Section {
            if model.status != .notDetermined {
                StackingValueRow(label: String(localized: "While the App Is Closed"), value: model.pushTitle, valueID: "notifications.push")
                    .inkBotRowPadding(4)
                if model.canPush, let unopened = SettingsWords.unopenedAlerts(model.unopened) {
                    Text(unopened).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("notifications.unopened")
                }
            }
            Button("Send Test Notification") { model.sendTest() }
                .disabled(model.sendingTest || model.testBlocker != nil)
                .accessibilityIdentifier("notifications.test")
        } footer: {
            InkBotSectionFooter {
                VStack(alignment: .leading, spacing: dp(6)) {
                    if let note = model.testBlocker ?? model.testNote {
                        Text(note).accessibilityIdentifier("notifications.test-note")
                    }
                    if model.status != .notDetermined, let footer = model.pushFooter {
                        Text(footer)
                    }
                    if model.canPush, model.unopened > 0 { Text(SettingsWords.unopenedHint) }
                }
            }
        }
    }
}

/// A label and its value side by side while both fit on one line, the value under the label when they don't (UX study
/// #92: at Extra Large and the accessibility sizes the two squeezed into narrow wrapping columns).
private struct StackingValueRow: View {
    var label: String
    var value: String
    var valueID: String? = nil

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: dp(12)) {
                Text(label).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                valueText.lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(label).fixedSize(horizontal: false, vertical: true)
                valueText.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var valueText: some View {
        Text(value).foregroundStyle(Color.inkBotLabel2).accessibilityIdentifier(valueID ?? "")
    }
}
