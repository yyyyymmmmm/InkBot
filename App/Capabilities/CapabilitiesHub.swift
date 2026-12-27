// More › Capabilities and Settings › Tools & Extensions share these directory rows.
// All Hermes gateways keep their plugin directory; only writable gateways have the separate InkBot extension center.
// A connector issue opens Connectors for the bot of the newest issue, scrolled to it.

import SwiftUI
import UIKit

final class CapabilitiesHubController: UIHostingController<InkBotScaledRoot<CapabilitiesHubView>> {
    /// `settingsPage`: opened under Settings, so on the Mac its rows (and its pages' rows) are Settings' rows.
    init(services: any AppServices, settingsPage: Bool = false, reveal: String? = nil) {
        let router = SettingsRouter(services: services, navigation: nil)
        super.init(rootView: InkBotScaledRoot(CapabilitiesHubView(services: services, router: router, settingsPage: settingsPage, reveal: reveal)))
        title = settingsPage ? String(localized: "Tools & Extensions") : String(localized: "Capabilities")
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "capabilities.hub"
        #if targetEnvironment(macCatalyst)
        view.backgroundColor = InkBotPalette.paneGroupedPage
        #endif
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        rootView.router.navigation = navigationController
    }
}

@MainActor enum CapabilitiesPages {
    /// Reuse the established catalog, Git installer and installed-plugin controls. Their
    /// models must start on the profile selected in the center, even when opened from search.
    static func deployment(router: SettingsRouter, settingsPage: Bool, reveal: String? = nil) -> UIViewController {
        let services = router.services
        let account = services.account?.id
        func open(_ profile: String, market: Bool) {
            guard let account, services.account?.id == account,
                  services.bots.contains(where: { !$0.hidden && $0.id == profile }),
                  router.navigation?.topViewController is SettingsPageController<InkBotDeploymentView>
            else { return }
            if market {
                let model = CapabilitiesModel(services: services, profile: profile, tab: .plugins, botLocked: true)
                model.settingsPage = settingsPage
                router.push(MarketplaceController(model: model, router: router, kind: .plugins))
            } else {
                let page = CapabilitiesViewController(services: services, profile: profile, tab: .plugins,
                                                      botLocked: true, settingsPage: settingsPage)
                page.model.showInstalledPlugins = true
                router.push(page)
            }
        }
        return SettingsPageController(title: "扩展与更新", InkBotDeploymentView(
            services: services, updateRouter: router, reveal: reveal,
            openPlugins: { open($0, market: false) },
            openMarket: { open($0, market: true) }
        ))
    }

    /// The page for one list: Connectors with an issue is the newest issue's bot, scrolled to it; otherwise Hermes'.
    static func page(_ tab: CapabilitiesTab, services: any AppServices, settingsPage: Bool = false) -> UIViewController {
        if tab == .connectors, let newest = ServerIssues.shared.issues.first {
            return CapabilitiesViewController(services: services, profile: newest.profile, tab: .connectors, focus: newest.name,
                                              settingsPage: settingsPage)
        }
        let page = CapabilitiesViewController(services: services, profile: nil, tab: tab, settingsPage: settingsPage)
        if tab == .plugins { page.model.showInstalledPlugins = true }
        return page
    }

    /// A link to one list (Settings' search): its page over Capabilities, so Back goes to the four rows.
    static func pages(_ tab: CapabilitiesTab, services: any AppServices, settingsPage: Bool = false) -> [UIViewController] {
        [CapabilitiesHubController(services: services, settingsPage: settingsPage), page(tab, services: services, settingsPage: settingsPage)]
    }
}

extension CapabilitiesTab {
    var purpose: String {
        switch self {
        case .skills: String(localized: "Find skills for research, writing and more")
        case .tools: String(localized: "Choose what your agent can run")
        case .connectors: String(localized: "Bring files and apps into chat")
        case .plugins: String(localized: "Add extensions and manage updates")
        }
    }

    /// Match the outline symbols used in Settings.
    var symbol: String {
        switch self {
        case .skills: "sparkles"
        case .tools: "hammer"
        case .connectors: "powerplug"   // Mac polish #90: the plug, as in More and Tabs (the dotted triangle is Spawn Tree's)
        case .plugins: "puzzlepiece.extension"
        }
    }
}

struct CapabilitiesHubView: View {
    let services: any AppServices
    let router: SettingsRouter
    var settingsPage = false
    var reveal: String? = nil
    @State private var revealed: String?
    @State private var didReveal = false

    /// Also gates both search results so they never lead to a missing control.
    static func canUpdatePlugins(_ app: AppModel?) -> Bool {
        guard let app, app.account != nil, !app.isReadOnlyGateway else { return false }
        return app.settingsHub.capabilitiesStore?.readOnlyGateway != true
    }

    static let composioFooter = String(localized: "Apps through your own Composio API key, shared by the bots you choose.")
    static var showsComposio: Bool { ConnectAppsFeature.isOn }

    var body: some View {
        let status = CapabilitiesIssues.moreStatus()
        let unified = Self.canUpdatePlugins(services as? AppModel)
        let updateCount = PluginUpdateReminder.shared.hubValue
        let updatesInCenter = unified && !DeviceWord.isMac
        ScrollViewReader { proxy in
            List { Group {
                if unified {
                    deploymentSection(value: PluginUpdateReminder.shared.deploymentValue)
                }
                Section {
                    ForEach(CapabilitiesTab.allCases) { tab in
                        let issue = tab == .connectors ? status : nil
                        let updates = tab == .plugins && !updatesInCenter ? updateCount : nil
                        NavRow(title: tab.title, systemImage: tab.symbol, value: issue?.text ?? updates, valueIsIssue: issue != nil) {
                            router.push(CapabilitiesPages.page(tab, services: services, settingsPage: settingsPage))
                        }
                            .accessibilityLabel(tab.title)
                            .accessibilityValue(issue?.spoken ?? updates ?? "")
                            .accessibilityHint(DeviceWord.isMac ? "" : tab.purpose)
                            .accessibilityIdentifier("capabilities.row.\(tab.rawValue)")
                    }
                }
                if settingsPage, router.gatewaySettings?.configStore != nil {
                    Section {
                        SettingsLink(item: .config("browser"), router: router)
                        SettingsToolLink(id: "webhooks", router: router)
                    }
                }
                if Self.showsComposio && services.account != nil {
                    Section {
                        NavRow(title: DeviceWord.isMac ? ComposioRow.title : String(localized: "Apps"),
                               systemImage: ComposioRow.symbol, value: DeviceWord.isMac ? nil : ComposioRow.title) {
                            router.push(ConnectAppsScreens.makeRoot(services: services))
                        }
                        .accessibilityHint(DeviceWord.isMac ? "" : Self.composioFooter)
                        .accessibilityIdentifier("capabilities.row.composio")
                    } footer: {
                        if DeviceWord.isMac { InkBotSectionFooter { Text(Self.composioFooter) } }
                    }
                }
                if DeviceWord.isMac, let app = services as? AppModel, unified {
                    PluginUpdateControls(app: app, router: router, revealed: revealed)
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .inkBotSettingsList(settingsPage: settingsPage)
            #if targetEnvironment(macCatalyst)
            .contentMargins(.top, MacInset.top(otherwise: 0), for: .scrollContent)   // [mac] Stress test 2026-10-28 #53
            #endif
            .task {
                guard let reveal, !didReveal else { return }
                didReveal = true
                try? await Task.sleep(for: .milliseconds(350))
                InkBotMotion.withAnimation { proxy.scrollTo(reveal, anchor: .center) }
                revealed = reveal
                try? await Task.sleep(for: .seconds(1.4))
                revealed = nil
            }
        }
    }

    private func deploymentSection(value: String?) -> some View {
        let updating = AddOnUpdate.shared.busy
        return Section {
            NavRow(title: "扩展与更新", systemImage: "shippingbox", value: updating ? nil : value) {
                guard !AddOnUpdate.shared.busy, Self.canUpdatePlugins(services as? AppModel),
                      !(router.navigation?.topViewController is SettingsPageController<InkBotDeploymentView>) else { return }
                router.push(CapabilitiesPages.deployment(router: router, settingsPage: settingsPage))
            }
            .disabled(updating)
            .accessibilityValue(updating ? "" : value ?? "")
            .accessibilityIdentifier("settings.inkbot-deployment")
            .revealRow("row:inkbot-deployment", revealed)
        } footer: {
            if updating { InkBotSectionFooter { Text("Manage extensions after the plugin update finishes.") } }
        }
    }
}

/// The account-wide plugin check is separate from a single agent’s deployment inventory.
struct PluginUpdateControls: View {
    let app: AppModel
    let router: SettingsRouter
    let revealed: String?
    var recheck: (() -> Void)? = nil
    var checkStatus: String? = nil
    var checking = false
    @State private var checkAutomatically = true

    var body: some View {
        let update = AddOnUpdate.shared
        let busy = recheck == nil ? (update.busy && update.pluginRun) : checking
        Section {
            Toggle(isOn: Binding(get: { checkAutomatically }, set: { on in
                guard let account = app.account?.id else { return }
                checkAutomatically = on
                PluginUpdateReminder.setAutomatic(on, account: account)
                if on { PluginUpdateFlow.shared.afterLaunch(model: app) }
                else { PluginUpdateFlow.shared.cancelLaunchCheck() }
                AppLog.note("settings", "automatic plugin update checks \(on ? "on" : "off")")
            })) {
                SettingsRowLabel(title: String(localized: "Check Automatically"), systemImage: "arrow.triangle.2.circlepath")
            }
            .onAppear { checkAutomatically = PluginUpdateReminder.isAutomatic(account: app.account?.id) }
            .onReceive(NotificationCenter.default.publisher(for: .inkBotGatewayDidSwitch)) { _ in
                checkAutomatically = PluginUpdateReminder.isAutomatic(account: app.account?.id)
            }
            .accessibilityHint(PluginUpdateReminder.autoCheckFooter)
            .help(PluginUpdateReminder.autoCheckFooter)
            .accessibilityIdentifier("settings.plugin-update-checks")
            .revealRow("row:plugin-update-checks", revealed)
            Button {
                if let recheck { recheck() }
                else { PluginUpdateFlow.shared.run(model: app, from: router.presenter) }
            } label: {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: recheck != nil ? String(localized: "Check for Updates")
                                     : (busy ? update.rowLabel : SettingsSearch.checkPluginUpdatesLabel),
                                     systemImage: "arrow.down.circle",
                                     value: busy ? nil : (recheck == nil ? PluginUpdateReminder.shared.hubValue : checkStatus))
                    Spacer(minLength: 16)
                    if busy { ProgressView().controlSize(.small) }
                    else if recheck == nil { SettingsChevron() }
                }
                .contentShape(Rectangle())
            }
            .inkBotMacFormRowHeight()
            .inkBotMacRowHover()
            .accessibilityAddTraits(.isButton)
            .disabled(recheck != nil && checking)
            .accessibilityIdentifier("settings.check-plugin-updates")
            .revealRow("row:check-plugin-updates", revealed)
        } header: {
            if recheck == nil { InkBotSectionLabel { Text("Plugin Updates") } }
        }
    }
}
