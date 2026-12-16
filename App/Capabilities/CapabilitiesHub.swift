// [cap-pages] More › Capabilities (owner 2026-11-03: one home per page; tabs only to flip between lists of one kind).
// The extension center owns plugin discovery and installation on writable Hermes gateways. Read-only gateways retain the directory.
// with its own Bot row, search and ⋯. Settings › Tools & Workspace › Capabilities opens this same page. A connector issue is
// on its row ("1 Issue", red), and the row then opens Connectors for the bot of the newest one, scrolled to it (3x §8.5).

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
    static func deployment(router: SettingsRouter, settingsPage: Bool) -> UIViewController {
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
            services: services,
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
        return CapabilitiesViewController(services: services, profile: nil, tab: tab, settingsPage: settingsPage)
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
    @State private var checkAutomatically = true

    /// Also gates both search results so they never lead to a missing control.
    static func canUpdatePlugins(_ app: AppModel?) -> Bool {
        guard let app, let account = app.account, !account.isOpenClaw, !app.isReadOnlyGateway else { return false }
        return app.settingsHub.capabilitiesStore?.readOnlyGateway != true
    }

    static let footer = String(localized: "Each bot has its own. Choose the bot at the top of each page.")
    static let composioFooter = String(localized: "Apps through your own Composio API key, shared by the bots you choose.")
    static var showsComposio: Bool { ConnectAppsFeature.isOn }

    var body: some View {
        let status = CapabilitiesIssues.moreStatus()
        let unified = Self.canUpdatePlugins(services as? AppModel)
        ScrollViewReader { proxy in
            List { Group {
                if unified {
                    deploymentSection
                }
                Section {
                    ForEach(CapabilitiesTab.allCases.filter { !unified || $0 != .plugins }) { tab in
                        let issue = tab == .connectors ? status : nil
                        // [plugin-updates] Plugins says how many have an update ("2 Updates").
                        let updates = tab == .plugins ? PluginUpdateReminder.shared.hubValue : nil
                        directoryLink(tab, value: issue?.text ?? updates, issue: issue != nil)
                            .accessibilityLabel(tab.title)
                            .accessibilityValue(issue?.spoken ?? updates ?? "")
                            .accessibilityHint(DeviceWord.isMac ? "" : tab.purpose)
                            .accessibilityIdentifier("capabilities.row.\(tab.rawValue)")
                    }
                } footer: { InkBotSectionFooter {
                    Text(Self.footer)
                } }
                if settingsPage, router.gatewaySettings?.configStore != nil {
                    Section {
                        SettingsLink(item: .config("browser"), router: router)
                        SettingsToolLink(id: "webhooks", router: router)
                    }
                }
                if Self.showsComposio && services.account != nil {
                    Section {
                        NavRow(title: ComposioRow.title, systemImage: ComposioRow.symbol) {
                            router.push(ConnectAppsScreens.makeRoot(services: services))
                        }
                        .accessibilityIdentifier("capabilities.row.composio")
                    } footer: { InkBotSectionFooter {
                        Text(Self.composioFooter)
                    } }
                }
                if let app = services as? AppModel, Self.canUpdatePlugins(app) {
                    pluginUpdatesSection(app: app)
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

    @ViewBuilder private func directoryLink(_ tab: CapabilitiesTab, value: String?, issue: Bool) -> some View {
        let open = { router.push(CapabilitiesPages.page(tab, services: services, settingsPage: settingsPage)) }
        if DeviceWord.isMac {
            NavRow(title: tab.title, systemImage: tab.symbol, value: value, valueIsIssue: issue, action: open)
        } else {
            Button(action: open) {
                HStack(spacing: dp(12)) {
                    SettingsIndexIcon(symbol: tab.symbol)
                    VStack(alignment: .leading, spacing: dp(4)) {
                        InkBotFormRow(value: value, valueColor: issue ? Color.inkBotRed : nil, controlSuppliesValue: true) {
                            Text(tab.title).font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                        }
                        Text(tab.purpose).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsChevron()
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, dp(6))
                .contentShape(Rectangle())
            }
        }
    }

    private var deploymentSection: some View {
        let updating = AddOnUpdate.shared.busy
        return Section {
            NavRow(title: "扩展与更新", systemImage: "shippingbox", value: PluginUpdateReminder.shared.hubValue) {
                guard !AddOnUpdate.shared.busy, Self.canUpdatePlugins(services as? AppModel),
                      !(router.navigation?.topViewController is SettingsPageController<InkBotDeploymentView>) else { return }
                router.push(CapabilitiesPages.deployment(router: router, settingsPage: settingsPage))
            }
            .disabled(updating)
            .accessibilityValue(PluginUpdateReminder.shared.hubValue ?? "")
            .accessibilityIdentifier("settings.inkbot-deployment")
            .revealRow("row:inkbot-deployment", revealed)
        } footer: { InkBotSectionFooter {
            if updating {
                Text("正在更新插件，请在更新完成后管理 InkBot 扩展。")
            } else {
                Text("浏览插件市场、管理已安装插件，或为智能体部署技能与提示词。")
            }
        } }
    }

    @ViewBuilder
    private func pluginUpdatesSection(app: AppModel) -> some View {
        let update = AddOnUpdate.shared
        let busy = update.busy && update.pluginRun
        Section {
            Toggle(isOn: Binding(get: { checkAutomatically }, set: { on in
                guard let account = app.account?.id else { return }
                checkAutomatically = on
                PluginUpdateReminder.setAutomatic(on, account: account)
                if !on { PluginUpdateFlow.shared.cancelLaunchCheck() }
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
                PluginUpdateFlow.shared.run(model: app, from: router.presenter)
            } label: {
                HStack(spacing: dp(12)) {
                    SettingsRowLabel(title: busy ? update.rowLabel : SettingsSearch.checkPluginUpdatesLabel,
                                     systemImage: "arrow.down.circle")
                    Spacer(minLength: 16)
                    if busy { ProgressView().controlSize(.small) } else { SettingsChevron() }
                }
                .contentShape(Rectangle())
            }
            .inkBotMacFormRowHeight()
            .inkBotMacRowHover()
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("settings.check-plugin-updates")
            .revealRow("row:check-plugin-updates", revealed)
        } header: { InkBotSectionLabel {
            Text("Plugin Updates")
        } } footer: { InkBotSectionFooter {
            Text(PluginUpdateReminder.autoCheckFooter)
        } }
    }
}
