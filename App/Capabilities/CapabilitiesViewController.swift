// One page per capability. Each directory switches between the bot’s items and discovery.
// Searching spans both lists and leaves the previous selection intact.

import SwiftUI
import UIKit

final class CapabilitiesViewController: UIHostingController<InkBotScaledRoot<CapabilitiesView>>, UISearchResultsUpdating {
    let model: CapabilitiesModel
    private var searchCapsule: PageBarCapsule?

    /// Pages opened from a specific bot’s settings keep that bot locked. `settingsPage`: opened under Settings, so on the Mac its rows are Settings' rows.
    init(services: any AppServices, profile: String?, tab: CapabilitiesTab, focus: String? = nil, botLocked: Bool = false,
         settingsPage: Bool = false) {
        let model = CapabilitiesModel(services: services, profile: profile, tab: tab, botLocked: botLocked)
        model.focusServer = focus
        model.settingsPage = settingsPage
        self.model = model
        let router = SettingsRouter(services: services, navigation: nil)
        super.init(rootView: InkBotScaledRoot(CapabilitiesView(model: model, router: router, botLocked: botLocked, settingsPage: settingsPage)))
        title = tab.title
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "capabilities.\(tab.rawValue)"
        model.presenter = self
        if DeviceWord.isMac && tab == .plugins {
            // Keep plugin search visible above the list, separate from the Settings window's own search.
            let search = UISearchController(searchResultsController: nil)
            search.searchResultsUpdater = self
            search.obscuresBackgroundDuringPresentation = false
            search.searchBar.placeholder = tab.prompt
            search.searchBar.autocorrectionType = .no
            search.searchBar.autocapitalizationType = .none
            search.searchBar.searchTextField.accessibilityIdentifier = "capabilities.search.field"
            #if targetEnvironment(macCatalyst)
            search.searchBar.searchTextField.font = MacType.row
            #endif
            definesPresentationContext = true
            navigationItem.preferredSearchBarPlacement = .stacked
            navigationItem.hidesSearchBarWhenScrolling = false
            navigationItem.searchController = search
        } else {
            let capsule = PageBarCapsule.search(on: self, page: "capabilities", placeholder: tab.prompt, updater: self)
            searchCapsule = capsule
        }
        installMenu()
        if !DeviceWord.isMac {
            let button = UIButton(type: .system)
            button.accessibilityIdentifier = "capabilities.bot"
            navigationItem.titleView = button
            observeAgentScope()
        }
    }

    /// The whole two-line title is the switcher. Never offer a way out of a bot-specific page.
    private func observeAgentScope() {
        guard let button = navigationItem.titleView as? UIButton else { return }
        let (name, bots, profile) = withObservationTracking {
            (model.botName, model.pickerBots, model.profile)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeAgentScope() }
        }
        let canSwitch = !rootView.botLocked && bots.count > 1
        let menu = canSwitch ? UIMenu(children: bots.map { bot in
            UIAction(title: bot.name, state: bot.id == profile ? .on : .off) { [weak model] _ in
                guard let model, bot.id != model.profile, model.pickerBots.contains(where: { $0.id == bot.id }) else { return }
                Haptics.play(.selection)
                model.profile = bot.id
            }
        }) : nil
        AgentScopeTitle.update(button, title: model.tab.title, name: name, menu: menu)
    }

    /// The trailing `ellipsis` menu (3x §3.2): what it holds depends on the list, read when it opens.
    private func installMenu() {
        if model.tab == .connectors, !model.readOnly {
            let add = UIBarButtonItem(image: InkGlyph.barImage("plus"), primaryAction: UIAction { [weak self] _ in
                guard let self, !self.model.readOnly else { return }
                self.addConnector()
            })
            add.accessibilityLabel = String(localized: "Add Your Own…")
            add.accessibilityIdentifier = "connectors.add"
            if !DeviceWord.isMac {
                add.width = InkBotHeaderMetrics.action
                searchCapsule?.searchItem?.width = InkBotHeaderMetrics.action
            }
            navigationItem.rightBarButtonItems = [add, searchCapsule?.searchItem].compactMap { $0 }
            return
        }
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            MainActor.assumeIsolated { done(self?.menuItems() ?? []) }
        }])
        let item = UIBarButtonItem(image: InkGlyph.barImage("ellipsis"), menu: menu)
        item.accessibilityLabel = String(localized: "\(model.tab.title) Actions")
        item.accessibilityIdentifier = "capabilities.more"
        if !DeviceWord.isMac {
            item.width = InkBotHeaderMetrics.action
            searchCapsule?.searchItem?.width = InkBotHeaderMetrics.action
        }
        navigationItem.rightBarButtonItems = [item, searchCapsule?.searchItem].compactMap { $0 }   // [morepages] ⋯ at the edge, Search inside it
    }

    private func menuItems() -> [UIMenuElement] {
        let model = self.model
        var items: [UIMenuElement] = [UIAction(title: String(localized: "Refresh"), image: UIImage(systemName: "arrow.clockwise")) { _ in Task { await model.refresh() } }]
        switch model.tab {
        case .skills:
            if !model.readOnly {
                let check = UIAction(title: model.checkingSkillUpdates ? String(localized: "Checking for Updates…") : String(localized: "Check for Updates"),
                                     image: UIImage(systemName: "arrow.down.circle")) { _ in model.checkSkillUpdates(silent: false) }
                if model.checkingSkillUpdates || model.updatingSkills || !model.isConnected { check.attributes = .disabled }
                items.append(check)
            }
            items.append(UIAction(title: String(localized: "Marketplace"), image: UIImage(systemName: "bag")) { [weak self] _ in   // [marketplace]
                guard let self else { return }
                self.rootView.router.push(MarketplaceController(model: model, router: self.rootView.router, kind: .skills))
            })
            if model.hasUsage, !model.readOnly {
                let action = UIAction(title: String(localized: "Disable Unused"), image: UIImage(systemName: "moon.zzz")) { _ in model.disableUnused() }
                if model.unusedSkills.isEmpty || model.disabling != nil { action.attributes = .disabled }
                items.append(action)
            }
        case .tools:
            let usable = model.toolUsage != nil
            items.append(UIMenu(title: String(localized: "Sort"), options: [.displayInline, .singleSelection], children: ToolSort.allCases.map { sort in
                let action = UIAction(title: sort.title, state: model.effectiveSort == sort ? .on : .off) { _ in model.toolSort = sort }
                if !usable, sort != .name { action.attributes = .disabled }
                return action
            }))
        case .connectors: break
        case .plugins:   // [find-plugins]
            if !model.readOnly, !model.pluginsUnavailable, let app = (model.services as? AppModel) ?? M2Wiring.model {
                items.append(UIAction(title: String(localized: "Check for Updates"), image: UIImage(systemName: "arrow.down.circle")) { [weak self] _ in
                    PluginUpdateFlow.shared.run(model: app, from: self)
                })
            }
            items.append(UIAction(title: String(localized: "Marketplace"), image: UIImage(systemName: "bag")) { [weak self] _ in   // [marketplace]
                guard let self else { return }
                self.rootView.router.push(MarketplaceController(model: model, router: self.rootView.router, kind: .plugins))
            })
            if !model.readOnly, !model.pluginsUnavailable {
                items.append(UIAction(title: String(localized: "Install from Git…"), image: UIImage(systemName: "plus")) { [weak self] _ in
                    guard let self else { return }
                    self.rootView.router.push(PluginInstallController(model: model, router: self.rootView.router))
                })
            }
        }
        return items
    }

    func addConnector() {
        AddConnectorController.present(model: model, from: self) { [weak self] name in
            guard let self, let server = self.model.servers?.first(where: { $0.name == name }) else { return }
            self.model.showConnectedConnectors = true
            self.rootView.router.push(ConnectorPageController(model: self.model, server: server, router: self.rootView.router))
        }
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The legacy Extensions page can open Plugins after hiding its own SwiftUI bar.
        if model.tab == .plugins, navigationController?.isNavigationBarHidden == true {
            navigationController?.setNavigationBarHidden(false, animated: animated)
        }
        searchCapsule?.restoreIfTyped()   // [morepages]
        rootView.router.navigation = navigationController
        model.presenter = self
        model.managed?.presenter = self   // [connectors]
        model.appear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        model.disappear()
    }

    func updateSearchResults(for searchController: UISearchController) {
        searchCapsule?.updateSearchState()   // [morepages]
        model.query = searchController.searchBar.text ?? ""
    }
}

struct CapabilitiesView: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter
    var botLocked = false
    /// [mac] Stress test 2026-10-28 round 9: opened from Settings (Skills, Tools, Plugins), so its rows are the
    /// Settings pages' rows (`inkBotMacForm(settings:)`); More's Capabilities keeps its own.
    var settingsPage = false
    @State private var allowsDirectoryCards = false

    private var sharesDirectoryBackdrop: Bool { model.tab != .tools && !Theme.isDesktop }

    private var connectorTitle: String {
        guard let servers = model.servers else { return String(localized: "Connected") }
        let count = servers.count + (model.managed?.apps.filter(\.isMine).count ?? 0)
        return String(localized: "Connected \(count)")
    }

    @ViewBuilder private var directoryTabs: some View {
        switch model.tab {
        case .skills:
            InkBotSegmentedTabs(tabs: [true, false], title: { $0 ? String(localized: "Installed") : String(localized: "Discover Skills") },
                            selection: $model.showInstalledSkills, identifier: "capabilities.skills.tabs")
        case .plugins:
            InkBotSegmentedTabs(tabs: [true, false], title: { $0 ? String(localized: "Installed") : String(localized: "Discover Plugins") },
                            selection: $model.showInstalledPlugins, identifier: "capabilities.plugins.tabs")
        case .connectors:
            InkBotSegmentedTabs(tabs: [true, false], title: { $0 ? connectorTitle : String(localized: "Available to Connect") },
                            selection: $model.showConnectedConnectors, identifier: "capabilities.connectors.tabs")
        case .tools:
            if let items = model.toolsets, !items.isEmpty {
                InkBotSegmentedTabs(tabs: ToolFilter.allCases, title: { $0.title(in: items) },
                                selection: $model.toolFilter, identifier: "capabilities.tools.tabs")
            }
        }
    }

    private var directory: some View {
        let _ = Theme.touch()
        let searching = !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 0) {
            if !searching {
                directoryTabs
                    .padding(.horizontal, dp(SettingsListMetrics.pageInset))
                    .padding(.top, dp(SettingsListMetrics.sectionSpacing))
            }
            if sharesDirectoryBackdrop {
                directoryResults(searching: searching).clipped()
            } else {
                directoryResults(searching: searching)
            }
        }
        .id(model.profile)
        .background {
            if sharesDirectoryBackdrop {
                PageBackdropLayer(allowsCards: $allowsDirectoryCards, directorySearch: searching).ignoresSafeArea()
            } else {
                Color.inkBotGroupedPage.ignoresSafeArea()
            }
        }
    }

    @ViewBuilder private func directoryResults(searching: Bool) -> some View {
        if model.tab == .connectors {
            // Keep discovery's category and scroll position while searching across both tabs.
            directoryList(search: false)
                .opacity(searching ? 0 : 1)
                .allowsHitTesting(!searching)
                .accessibilityHidden(searching)
                .overlay { if searching { directoryList(search: true) } }
        } else {
            directoryList(search: searching)
        }
    }

    private func directoryList(search: Bool) -> some View {
        List { Group {
            if model.tab == .connectors {
                ConnectorsSections(model: model, router: router, directoryOnly: !search)
            } else {
                refreshFailure
                pageSections
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .listStyle(.insetGrouped)
        #if targetEnvironment(macCatalyst)
        .listSectionSpacing(dp(20))
        .contentMargins(.horizontal, dp(20), for: .scrollContent)
        .contentMargins(.top, dp(10), for: .scrollContent)
        #endif
        .inkBotGroupedPage(parentAllowsCards: sharesDirectoryBackdrop ? allowsDirectoryCards : nil)
        .accessibilityIdentifier("capabilities.list")
        .refreshable { await model.refresh() }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if !DeviceWord.isMac { directory }
                else { list }
            }
                // [capabilities] 3x §17.5 e (DECISION R3-c): opened from an issue, the failing connector is scrolled into
                // view once its list is there; the order of the list is unchanged.
                .onChange(of: model.focusTarget, initial: true) { _, target in
                    guard let target else { return }
                    model.focusServer = nil
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))   // the rows are laid out first
                        if InkBotMotion.reduced { proxy.scrollTo(target, anchor: .center) } else { withAnimation { proxy.scrollTo(target, anchor: .center) } }
                        model.spokenServer = target
                    }
                }
        }
    }

    @ViewBuilder private var refreshFailure: some View {
        if let failed = model.refreshFailed, failed == model.tab, failed != .tools || model.isConnected {
            Section {
                InkBotResponsiveRow {
                    Text("Couldn’t refresh. Showing the last list.")
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        .fixedSize(horizontal: false, vertical: true)
                } trailing: {
                    InkBotAsyncButton(String(localized: "Try Again"), role: .secondary, loadingTitle: String(localized: "Refreshing…")) { await model.refresh() }
                }
                .padding(.vertical, dp(4))
                .accessibilityIdentifier("capabilities.refresh-failed")
            }
        }
    }

    @ViewBuilder private var pageSections: some View {
        switch model.tab {
        case .skills: SkillsSections(model: model, router: router, settingsPage: settingsPage)
        case .tools: ToolsetsSections(model: model, router: router)
        case .connectors: ConnectorsSections(model: model, router: router)
        case .plugins: PluginsSections(model: model, router: router)
        }
    }

    private var list: some View {
        List { Group {
            // The bot in its own grouped row at the top, drawn as on the other per-bot More pages (UX study #49):
            // everything below is that bot's.
            Section {
                // From a bot's own page the card stays that bot's: it can't switch away (UX study #187), so it's a plain
                // row, not a menu with one choice.
                if botLocked {
                    LabeledContent {
                        Text(model.botName).foregroundStyle(Color.inkBotLabel2)
                    } label: {
                        HStack(spacing: dp(12)) {
                            if let bot = model.pickerBots.first(where: { $0.id == model.profile }) {
                                HeadImage(raw: bot.head, profile: bot.id, size: dp(28))
                            }
                            Text("Bot").foregroundStyle(Color.inkBotLabel)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("capabilities.bot")
                } else {
                    MoreBotPicker(bots: model.pickerBots, selection: Binding(get: { model.profile }, set: { id in
                        guard id != model.profile else { return }
                        Haptics.play(.selection)
                        model.profile = id
                    }), identifier: "capabilities.bot")
                }
            }
            if model.tab == .tools, model.toolsets?.isEmpty == false, model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section {
                    directoryTabs
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            refreshFailure
            pageSections
        }.inkBotMacSettingsRowInsets() }
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        // [mac] Stress test 2026-10-28 round 8: the empty states (No Tools, No Plugins) know the list's height, so they
        // are centred in the room under the Bot row. Without it they had their 280 pt floor, too short for Plugins'
        // symbol, title, line and button: ContentUnavailableView dropped the symbol and its title stood about 80 pt
        // higher than Tools'.
        .inkBotMacListHeight()
        .inkBotSettingsList(settingsPage: settingsPage)
        #if targetEnvironment(macCatalyst)
        .contentMargins(.top, MacInset.top(otherwise: 0), for: .scrollContent)   // [mac] Stress test 2026-10-28 #53
        #endif
        .accessibilityIdentifier("capabilities.list")
        .refreshable { await model.refresh() }
    }

}

/// Keep the segment width aligned with the grouped rows. InkBotSegmentedTabs switches to
/// a menu at accessibility sizes and respects desktop styling and the app's UI scale.
struct CapabilityTabs<Selection: Hashable>: View {
    let options: [(title: String, value: Selection)]
    @Binding var selection: Selection
    let identifier: String

    var body: some View {
        Section {
            InkBotSegmentedTabs(tabs: options.map(\.value), title: { value in
                options.first { $0.value == value }?.title ?? ""
            }, selection: $selection, identifier: identifier)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }
}

// MARK: - Skills

struct SkillsSections: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter
    var settingsPage = false

    @State private var category: String?
    private var searching: Bool { !model.hubTerm.isEmpty }

    var body: some View {
        if DeviceWord.isMac && !searching {
            CapabilityTabs(options: [(String(localized: "Installed"), true), (String(localized: "Discover Skills"), false)],
                           selection: $model.showInstalledSkills, identifier: "capabilities.skills.tabs")
        }
        notices
        if searching || model.showInstalledSkills { installed }
        if searching || !model.showInstalledSkills { discover }
    }

    @ViewBuilder private var notices: some View {
        let notices = model.installNotices.filter { $0.profile == model.profile }
        if !notices.isEmpty || model.skillsNotice != nil {
            Section {
                if let notice = model.skillsNotice {
                    NoticeRow(text: notice, symbol: "checkmark.circle.fill").accessibilityIdentifier("skills.notice")
                }
                ForEach(notices) { notice in
                    InstallNoticeRow(notice: notice)
                        .onChange(of: notice.done, initial: true) { _, _ in model.seen(notice) }
                        .onTapGesture { dismiss(notice) }
                        .accessibilityAddTraits(notice.done ? .isButton : [])
                        .accessibilityHint(notice.done ? "Dismisses" : "")
                        .accessibilityAction { dismiss(notice) }
                }
            }
        }
    }

    private func dismiss(_ notice: InstallNotice) {
        guard notice.done else { return }
        model.installNotices.removeAll { $0.id == notice.id }
    }

    @ViewBuilder private var installed: some View {
        if let skills = model.skills {
            let shown = model.shownSkills
            if !searching, !model.skillUpdates.isEmpty, !model.readOnly { updates }
            if skills.isEmpty, !searching {
                Section {
                    InkBotEmptyStateView(symbol: "sparkles", title: String(localized: "No Skills Installed"),
                                     text: String(localized: "Choose a skill to teach \(model.botName) a new task."), placement: .row) {
                        Button("Discover Skills") { model.showInstalledSkills = false }
                            .inkBotBorderedButtonStyle()
                            .accessibilityIdentifier("skills.empty.discover")
                    }
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("skills.empty")
                }
            } else if !shown.isEmpty {
                if searching || DeviceWord.isMac {
                    installedGroup(shown, title: searching ? String(localized: "Installed") : "", last: true)
                } else {
                    let inactive = shown.filter { !$0.enabled }
                    installedGroup(shown.filter(\.enabled), title: String(localized: "Enabled"), last: inactive.isEmpty)
                    installedGroup(inactive, title: String(localized: "Inactive Skills"), last: true)
                    if !model.available.isEmpty || SkillCatalogStore.shared.entries?.isEmpty == false {
                        Section {
                            Button {
                                Haptics.play(.selection)
                                model.showInstalledSkills = false
                            } label: {
                                HStack(spacing: dp(14)) {
                                    Image(systemName: "square.stack.3d.up.fill")
                                        .font(Font.inkBot(.title2))
                                        .foregroundStyle(Color.inkBotTintText)
                                        .frame(width: SkillRowMetrics.slot).accessibilityHidden(true)
                                    Text("Explore more skills")
                                        .font(Font.inkBot(.callout, weight: .semibold))
                                        .foregroundStyle(Color.inkBotLabel)
                                    Spacer(minLength: 0)
                                    SettingsChevron()
                                }
                                .padding(.vertical, dp(8))
                                .frame(minHeight: dp(60))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(InkBotPressStyle.card)
                            .listRowBackground(Color.inkBotGroupedCard)
                            .accessibilityIdentifier("skills.explore")
                        }
                    }
                }
            }
        } else if let error = model.skillsError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Skills"), reason: error) { Task { await model.reloadSkills() } }
        } else if !model.isConnected {
            Section { Text("Waiting for your gateway…").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
        } else {
            Section { ForEach(0..<3, id: \.self) { _ in SkeletonLine() } }
        }
    }

    @ViewBuilder private func installedGroup(_ skills: [SkillInfo], title: String, last: Bool) -> some View {
        if !skills.isEmpty {
            Section {
                ForEach(skills) { skill in
                    SkillRow(skill: skill, busy: !model.canEditSkills || model.toggling.contains(skill.name),
                             toggle: { model.setSkill(skill, enabled: $0) },
                             open: { router.push(SkillPageController(model: model, skill: skill, settingsPage: settingsPage)) })
                }
            } header: {
                if !title.isEmpty { skillHeading(title, count: skills.count) }
            } footer: {
                if last {
                    InkBotSectionFooter {
                        if let progress = model.disabling {
                            Text("Turning off \(progress.done) of \(progress.total)…").accessibilityIdentifier("skills.disabling")
                        } else if !model.isConnected {
                            Text("Waiting for your gateway. Showing the last list.")
                        } else if !searching { Text("Changes apply to new chats.") }
                    }
                }
            }
        }
    }

    @ViewBuilder private func skillHeading(_ title: String, count: Int) -> some View {
        if DeviceWord.isMac {
            InkBotSectionLabel { Text(title) }
        } else {
            ConnectorGroupHeader(title: title, count: count)
                .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
        }
    }

    @ViewBuilder private var discover: some View {
        let available = model.available
        let market = SkillCatalogStore.shared
        let matches = model.discoverableSkills(market.entries ?? [])
        let categories = SkillDiscovery.categories(available, matches)
        let active = !searching && categories.contains(category ?? "") ? category : nil
        let official = active.map { choice in available.filter { SkillPresentation.category($0.category) == choice } } ?? available
        let other = active.map { choice in matches.filter { SkillPresentation.category($0.category) == choice } } ?? matches

        if !searching, !DeviceWord.isMac {
            let feature = active == nil ? SkillDiscovery.feature(available) : nil
            if feature != nil || categories.count > 1 {
                Section {
                    VStack(spacing: dp(12)) {
                        if let feature {
                            Button {
                                router.push(SkillPreviewController(model: model, item: .official(feature.skill)))
                            } label: {
                                SkillFeature(feature: feature)
                            }
                            .buttonStyle(InkBotPressStyle.card)
                            .accessibilityIdentifier("skills.feature.\(feature.skill.name)")
                        }
                        if categories.count > 1 { filters(categories, active: active) }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
        }
        if !official.isEmpty {
            Section {
                ForEach(official) { skill in
                    OfficialSkillRow(skill: skill, installing: model.running.contains(skill.identifier),
                                     canInstall: model.canEditSkills,
                                     open: { router.push(SkillPreviewController(model: model, item: .official(skill))) },
                                     install: { model.install(skill) })
                }
            } header: { skillHeading(String(localized: "Available from Hermes"), count: official.count) }
        } else if let error = model.officialError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Skills"), reason: error) { Task { await model.reloadSkills() } }
        }
        if !searching && model.skills == nil, let error = model.skillsError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Skills"), reason: error) { Task { await model.reloadSkills() } }
        } else if !searching && !model.isConnected {
            Section { Text("Waiting for your gateway…").foregroundStyle(Color.inkBotLabel2) }
        } else if available.isEmpty, matches.isEmpty, model.officialError == nil, market.error == nil {
            if (model.skillsLoading && model.official == nil) || market.entries == nil {
                Section { InkBotDelayedProgressView(label: String(localized: "Loading skills…"), labelFont: Font.inkBot(.body)) }
            } else if searching, model.skills != nil, model.shownSkills.isEmpty, model.shownHub == nil, !model.hubSearching {
                Section { Text("No Results for “\(model.hubTerm)”").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            } else if !searching, model.skills != nil {
                Section {
                    InkBotEmptyStateView(symbol: "sparkles", title: String(localized: "No New Skills"),
                                     text: String(localized: "All available skills are already installed."), placement: .row) {
                        Button("View installed skills") { model.showInstalledSkills = true }
                            .inkBotBorderedButtonStyle()
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        if searching { HubSection(model: model, router: router) }
        if let active {
            if !other.isEmpty {
                Section {
                    ForEach(other) { entry in
                        SkillCatalogRow(entry: entry, installed: false) {
                            router.push(SkillCatalogEntryController(model: model, entry: entry, router: router))
                        }
                    }
                } header: { skillHeading(active, count: other.count) }
            }
        } else {
            SkillsMarketplaceSection(model: model, router: router, matches: matches)
        }
    }

    private func filters(_ categories: [String], active: String?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: dp(8)) {
                chip(String(localized: "All"), choice: nil, active: active)
                ForEach(categories, id: \.self) { title in
                    chip(title, choice: title, active: active)
                }
            }
        }
        .accessibilityIdentifier("skills.categories")
    }

    private func chip(_ title: String, choice: String?, active: String?) -> some View {
        let selected = choice == active
        return Button {
            guard !selected else { return }
            Haptics.play(.selection)
            category = choice
        } label: {
            Text(title)
                .font(Font.inkBot(.subheadline, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.inkBotGroupedCard : Color.inkBotLabel)
                .padding(.horizontal, dp(12))
                .padding(.vertical, dp(8))
                .frame(minWidth: dp(44), minHeight: dp(36))
                .background(selected ? Color.inkBotLabel : Color.inkBotGroupedCard, in: Capsule())
                .frame(minHeight: dp(44))
                .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.tile)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("skills.category.\(choice ?? "all")")
    }

    private var updates: some View {
        Section {
            ForEach(model.skillUpdates) { update in
                HStack(spacing: dp(12)) {
                    VStack(alignment: .leading, spacing: SkillRowMetrics.lineGap) {
                        Text(DisplayName.title(update.name))
                            .font(Font.inkBot(.body, weight: SkillRowMetrics.titleWeight))
                            .foregroundStyle(Color.inkBotLabel)
                        if !update.source.isEmpty {
                            Text(update.source)
                                .font(Font.inkBot(.caption))
                                .foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, SkillRowMetrics.pad)
                .accessibilityIdentifier("skill-update-\(update.name)")
            }
            if model.updatingSkills {
                HStack(spacing: dp(8)) {
                    ProgressView().controlSize(.small)
                    Text("Updating skills…")
                        .font(Font.inkBot(.subheadline))
                        .foregroundStyle(Color.inkBotLabel2)
                }
                .padding(.vertical, dp(4))
            } else {
                Button("Update All") { model.updateAllSkills() }
                    .font(Font.inkBot(.body, weight: .semibold))
                    .disabled(!model.canEditSkills)
                    .accessibilityIdentifier("skills.update-all")
            }
        } header: { InkBotSectionLabel {
            Text("Updates Available")
        } }
    }
}

extension View {
    /// [mac] Stress test 2026-10-28 round 6: a row's trailing switch with its label hidden takes only the switch's
    /// width on the Mac. The Mac's switch style gives its (empty) label all the room it can, so the row's subtitle
    /// stopped at about half the row ("Search the web an…") with ~300 pt free before the switch. Elsewhere nothing.
    @ViewBuilder func inkBotMacRowSwitch() -> some View {
        if DeviceWord.isMac { self.fixedSize() } else { self }
    }
}

/// The directory, installed rows and their loading bars use the same icon column.
/// Native desktop rows keep their own font and spacing.
@MainActor enum SkillRowMetrics {
    static var compact: Bool { !DeviceWord.isMac && !Theme.isDesktop && InkBotListStyle.compact }
    static var icon: CGFloat { Theme.isDesktop || DeviceWord.isMac ? 34 : SettingsListMetrics.iconSlot }
    static var side: CGFloat { InkBotFont.scaled(icon) }
    static var slot: CGFloat { side }
    static var gap: CGFloat { dp(SettingsListMetrics.iconGap) }
    static var lineGap: CGFloat { DeviceWord.isMac ? 1 : Theme.isDesktop ? 3 : InkBotListStyle.textGap }
    static var pad: CGFloat { Theme.isDesktop && !DeviceWord.isMac ? 3 : 0 }
    static var inset: CGFloat { Theme.isDesktop || DeviceWord.isMac ? dp(8) : 0 }
    // The surrounding settings list already adds its vertical insets.
    static var height: CGFloat {
        Theme.isDesktop || DeviceWord.isMac ? dp(54) : dp(SettingsListMetrics.minimumRowHeight - 2 * SettingsListMetrics.verticalInset)
    }
    static var titleWeight: Font.Weight { .regular }
    static var titleFont: Font { Font.inkBot(DeviceWord.isMac ? .callout : .body) }
    static var summaryFont: Font { Font.inkBot(DeviceWord.isMac || compact ? .footnote : .subheadline) }
}

/// An installed row opens the skill. Its switch is independent and never navigates.
struct SkillRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let skill: SkillInfo
    let busy: Bool
    let toggle: (Bool) -> Void
    let open: () -> Void

    var caption: String {
        var parts: [String] = []
        if skill.locked { parts.append(String(localized: "Locked")) }
        if let count = skill.usage, count > 0 {
            parts.append(count == 1 ? String(localized: "Used 1 time") : String(localized: "Used \(count) times"))
        }
        if let category = skill.category { parts.append(SkillPresentation.category(category)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let title = SkillPresentation.title(skill.name)
        let purpose = SkillPresentation.purpose(skill.name, description: skill.description)
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4))) : AnyLayout(HStackLayout(spacing: dp(12)))
        layout {
            Button(action: open) {
                let status = skill.locked ? String(localized: "Locked") : ""
                ConnectedAppLabel(title: title, subtitle: DeviceWord.isMac ? (purpose.isEmpty ? caption : purpose) : status, tone: .quiet) {
                    SkillIcon(name: skill.name, category: skill.category, size: SkillRowMetrics.icon)
                }
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(caption)
            .accessibilityHint(purpose)
            .accessibilityIdentifier("skill-row-\(skill.name)")
            let control = Toggle("Enabled", isOn: Binding(get: { skill.enabled }, set: { toggle($0) }))
                .tint(Color(uiColor: InkBotPalette.toggleOn))
                .disabled(busy)
                .accessibilityLabel(title)
                .accessibilityIdentifier("skill-switch-\(skill.name)")
            if stacked {
                control.padding(.bottom, dp(12))
            } else {
                control.labelsHidden().inkBotMacRowSwitch()
            }
        }
        .connectedRowInsets()
    }
}

struct OfficialSkillRow: View {
    let skill: OfficialSkill
    let installing: Bool
    let canInstall: Bool
    let open: () -> Void
    let install: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let title = SkillPresentation.title(skill.name)
        let purpose = SkillPresentation.purpose(skill.name, description: skill.description)
        let wide = typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(6))) : AnyLayout(HStackLayout(spacing: dp(14)))
        layout {
            Button(action: open) {
                HStack(alignment: wide ? .top : .center, spacing: SkillRowMetrics.gap) {
                    SkillIcon(name: skill.name, category: skill.category, size: SkillRowMetrics.icon)
                        .frame(width: SkillRowMetrics.slot).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SkillRowMetrics.lineGap) {
                        Text(title).font(SkillRowMetrics.titleFont).foregroundStyle(Color.inkBotLabel)
                        if DeviceWord.isMac {
                            Text(purpose.isEmpty ? SkillPresentation.category(skill.category) : purpose)
                                .font(SkillRowMetrics.summaryFont).foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(wide ? nil : 2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !canInstall && !installing { SettingsChevron() }
                }
                .padding(.vertical, SkillRowMetrics.inset)
                .frame(minHeight: SkillRowMetrics.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityHint(DeviceWord.isMac ? "" : purpose)
            .accessibilityIdentifier("skill-preview-\(skill.name)")
            if installing {
                ProgressView().frame(minWidth: dp(60), minHeight: dp(44))
                    .accessibilityLabel("Installing \(title)")
            } else if canInstall {
                SkillGetButton(name: title, action: install)
                    .accessibilityIdentifier("skill-get-\(skill.name)")
            }
        }
        .padding(.bottom, wide ? dp(12) : 0)
        .connectedRowInsets()
    }
}

struct SkillGetButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Get")
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotTintText)
                .padding(.horizontal, dp(10))
                .padding(.vertical, dp(8))
                .frame(minWidth: dp(60), minHeight: dp(34))
                .background(Color.inkBotTint.opacity(0.08), in: Capsule())
                .frame(minHeight: dp(44))
                .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.tile)
        .fixedSize()
        .accessibilityLabel("Get \(name)")
    }
}

/// Source sections keep their own installation and trust rules while sharing a category filter.
nonisolated enum SkillDiscovery {
    struct Feature {
        let skill: OfficialSkill
        let title: String
    }

    static func feature(_ skills: [OfficialSkill]) -> Feature? {
        if let skill = skills.first(where: { $0.name == "blender-mcp" }) {
            return Feature(skill: skill, title: String(localized: "Build a 3D scene in chat"))
        }
        if let skill = skills.first(where: { $0.name == "pdf-tools" }) {
            return Feature(skill: skill, title: String(localized: "Turn several PDFs into one"))
        }
        if let skill = skills.first(where: { $0.name == "web-search" || $0.name == "duckduckgo" }) {
            return Feature(skill: skill, title: String(localized: "Find the original sources"))
        }
        return nil
    }

    static func categories(_ official: [OfficialSkill], _ market: [MarketSkill]) -> [String] {
        var kinds = [String]()
        var seen = Set<String>()
        for key in official.map({ $0.category ?? "" }) + market.map(\.category) where seen.insert(key).inserted {
            let label = SkillPresentation.category(key)
            if !kinds.contains(label) { kinds.append(label) }
        }
        return kinds
    }
}

private struct SkillFeature: View {
    let feature: SkillDiscovery.Feature
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let skill = feature.skill
        HStack(spacing: dp(6)) {
            VStack(alignment: .leading, spacing: dp(12)) {
                HStack(spacing: dp(8)) {
                    SkillIcon(name: skill.name, category: skill.category, size: 22)
                    Text(SkillPresentation.title(skill.name)).font(Font.inkBot(.footnote, weight: .semibold))
                }
                Text(feature.title).font(Font.inkBot(.title3, weight: .inkBotBold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: dp(4)) {
                    Text("See how it works")
                    Image(systemName: "chevron.forward").font(Font.inkBot(.caption2, weight: .semibold))
                }
                .font(Font.inkBot(.footnote, weight: .semibold))
            }
            .padding(.leading, dp(20))
            .padding(.vertical, dp(16))
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                SkillFeatureArt(skill: skill)
                    .frame(width: dp(122), height: dp(134))
                    .accessibilityHidden(true)
            }
        }
        .padding(.trailing, dp(10))
        .frame(maxWidth: .infinity, minHeight: dp(146))
        .foregroundStyle(Color.inkBotLabel)
        .multilineTextAlignment(.leading)
        .background(Color.inkBotGroupedCard)
        .clipShape(RoundedRectangle(cornerRadius: dp(22), style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: dp(22), style: .continuous))
    }
}

private struct SkillFeatureArt: View {
    let skill: OfficialSkill

    var body: some View {
        ZStack {
            // The tilted construction grid continues behind the model.
            Canvas { context, size in
                let r = size.width / 2
                let y = size.height * 0.73
                var lines = Path()
                for i in -4...4 {
                    let offset = CGFloat(i) * r / 4
                    lines.move(to: CGPoint(x: 0, y: y + offset - r / 2))
                    lines.addLine(to: CGPoint(x: size.width, y: y + offset + r / 2))
                    lines.move(to: CGPoint(x: 0, y: y + offset + r / 2))
                    lines.addLine(to: CGPoint(x: size.width, y: y + offset - r / 2))
                }
                context.stroke(lines, with: .color(.indigo.opacity(0.32)), lineWidth: 1)
            }
            .mask(RadialGradient(colors: [.white, .clear], center: UnitPoint(x: 0.5, y: 0.7), startRadius: 12, endRadius: dp(75)))
            if skill.name == "blender-mcp" {
                Image(systemName: "cube.fill")
                    .resizable().scaledToFit()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.indigo)
                    .frame(width: dp(80), height: dp(86))
                    .shadow(color: .indigo.opacity(0.4), radius: dp(6), y: dp(10))
            } else {
                SkillIcon(name: skill.name, category: skill.category, size: 70)
                    .rotationEffect(.degrees(10))
                    .shadow(color: .indigo.opacity(0.32), radius: dp(7), y: dp(8))
            }
            Image(systemName: "sparkles")
                .font(Font.inkBot(.title2, weight: .semibold))
                .foregroundStyle(Color.inkBotTint)
                .offset(x: dp(39), y: dp(-40))
        }
    }
}

struct LoadErrorSection: View {
    var title: String
    var reason: String
    var retry: () -> Void

    var body: some View {
        Section {
            InkBotBanner(tone: .warning, title: title, message: reason, recordError: false,
                     actionTitle: String(localized: "Try Again"), onAction: retry)
                .listRowInsets(EdgeInsets(top: dp(4), leading: dp(4), bottom: dp(4), trailing: dp(4)))
                .listRowBackground(Color.clear)
                .inkBotDesktopBareRow()
        }
    }
}

/// A skill row's placeholder: its name and a line of its description, in the one placeholder (`InkBotSkeleton`).
struct SkeletonLine: View {
    var body: some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            InkBotSkeletonBar(width: dp(120), height: dp(15))
            InkBotSkeletonBar(height: dp(12))
        }
        .padding(.vertical, SkillRowMetrics.pad) // [compact] iOS look: the list row's own inset only
        .inkBotSkeletonShine()
    }
}

/// A one-line inline notice (3x §3: the app has no cross-page toast; notices live where they mean something).
struct NoticeRow: View {
    var text: String
    var symbol: String = "info.circle.fill"
    var tint: Color = .green
    var action: String?
    var run: (() -> Void)?
    var close: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(10)) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: dp(8)) {
                Text(text).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                if let action, let run { Button(action, action: run).inkBotBorderedButtonStyle().font(Font.inkBot(.subheadline, weight: .semibold)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let close {
                Button(action: close) { Image(systemName: "xmark").font(Font.inkBot(.footnote, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(Color.inkBotLabel2).frame(minWidth: dp(44), minHeight: dp(44))
                    .inkBotIconLabel("Close")   // [Mac AAA 2026-11-16] its name as the pointer's tip too
            }
        }
        .padding(.vertical, dp(4))
    }
}

struct InstallNoticeRow: View {
    let notice: InstallNotice

    var body: some View {
        HStack(spacing: dp(16)) {
            VStack(alignment: .leading, spacing: dp(4)) {
                Text(notice.title).font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                Text(notice.message).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if notice.done {
                Image(systemName: "checkmark.circle.fill").font(Font.inkBot(.title3)).foregroundStyle(Color.inkBotGreen).accessibilityHidden(true)
            } else {
                ProgressView()
            }
        }
        .padding(.vertical, dp(4))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("skill-install-progress-\(notice.name)")
    }
}

/// [Mac UI check 2026-11-13] ⌘R refreshes the list, as its pull and ⋯ › Refresh do (the Mac has no pull).
extension CapabilitiesViewController: KeyRefreshing {
    var keyRefresh: (() -> Void)? { { [weak self] in Task { await self?.model.refresh() } } }
}
