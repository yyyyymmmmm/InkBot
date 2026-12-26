// Capabilities › Tools (docs/spec/3x-capabilities.md §4): the bot's toolsets with a switch each, an "All Tools" switch,
// use counts, and a page per tool.

import SwiftUI
import UIKit

struct ToolsetsSections: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter

    private var searching: Bool { !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if let toolsets = model.toolsets {
            let shown = model.shownToolsets
            if !model.isConnected {
                Section {
                    NoticeRow(text: String(localized: "Waiting for your gateway. Showing the last list."),
                              symbol: "wifi.slash", tint: .inkBotLabel2)
                        .accessibilityIdentifier("tools.offline")
                }
            }
            if toolsets.isEmpty {
                Section {
                    InkBotEmptyStateView(symbol: "wrench.and.screwdriver", title: String(localized: "No Tools"),
                                     text: String(localized: "This gateway has no tools to turn on or off."), placement: .row) {
                        if model.isConnected {
                            InkBotAsyncButton(String(localized: "Refresh"), role: .secondary, loadingTitle: String(localized: "Refreshing…")) {
                                await model.refresh()
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .inkBotMacEmptyPlacement()
                    .inkBotMacListedEmptyState(above: 160)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("tools.empty")
                }
            } else if shown.isEmpty {
                emptySelection
            } else {
                // Keep the scope of the bulk action unambiguous. Search spans all segments.
                let showAllSwitch = !searching && model.toolFilter == .all && model.canEditTools
                if showAllSwitch { allTools }
                Section {
                    ForEach(shown) { toolset in
                        ToolsetRow(toolset: toolset, meta: model.toolMeta(toolset), busy: model.toolToggling.contains(toolset.name),
                                   readOnly: !model.canEditTools,
                                   toggle: { model.setToolset(toolset, enabled: $0) },
                                   open: { router.push(ToolsetPageController(model: model, toolset: toolset, router: router)) })
                    }
                } footer: {
                    if !showAllSwitch && model.isConnected && model.refreshFailed != .tools {
                        InkBotSectionFooter {
                            Text(model.readOnly ? String(localized: "This gateway is read-only.") : String(localized: "Changes apply to new chats."))
                        }
                    }
                }
            }
        } else if model.toolsTooOld {
            Section {
                Text("This gateway’s Hermes is too old to list tools here. Update Hermes on \(HostWord.updateTarget).")
                    .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12))
                HermesUpdateButton()
            }
        } else if let error = model.toolsError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Tools"), reason: error) { Task { await model.reloadTools() } }
        } else if !model.isConnected {
            Section { InkBotDelayedProgressView(label: String(localized: "Waiting for your gateway…"), labelFont: Font.inkBot(.body)) }
        } else {
            Section {
                ForEach(0..<4, id: \.self) { _ in
                    let side = SkillRowMetrics.side
                    HStack(spacing: dp(12)) {
                        InkBotSkeletonBar(width: side, height: side, radius: side * 0.24)
                            .frame(width: SkillRowMetrics.slot)
                        VStack(alignment: .leading, spacing: dp(8)) {
                            InkBotSkeletonBar(width: dp(94), height: dp(15))
                            if DeviceWord.isMac { InkBotSkeletonBar(height: dp(12)) }
                        }
                        let toggleHeight = dp(26)
                        InkBotSkeletonBar(width: dp(44), height: toggleHeight, radius: toggleHeight / 2)
                    }
                    .frame(minHeight: SkillRowMetrics.height)
                    .inkBotSkeletonShine()
                    .connectedRowInsets()
                }
            }
        }
    }

    private var allTools: some View {
        Section {
            Toggle(isOn: Binding(get: { model.allToolsOn }, set: { model.setAllTools($0) })) {
                SettingsRowLabel(title: String(localized: "All Tools"), systemImage: "hammer")
            }
            .tint(Color(uiColor: InkBotPalette.toggleOn))
            .disabled(!model.toolToggling.isEmpty)
            .accessibilityHint("Turn every tool on or off")
            .accessibilityIdentifier("toolset-switch-all")
        } footer: {
            InkBotSectionFooter { Text("Changes apply to new chats.") }
        }
    }

    private var emptySelection: some View {
        let setup = model.toolFilter == .setup
        let title = setup ? String(localized: "No Tools Need Setup") : String(localized: "No Tools Enabled")
        return Section {
            InkBotEmptyStateView(symbol: searching ? "magnifyingglass" : setup ? "checkmark.circle" : "switch.2",
                             title: searching ? String(localized: "No Results for “\(model.query)”") : title,
                             text: searching ? String(localized: "Try a tool name or what it does.") : nil, placement: .row) {
                Button(searching ? String(localized: "Clear Search") : String(localized: "Show All Tools")) {
                    Haptics.play(.selection)
                    if searching {
                        model.presenter?.navigationItem.searchController?.searchBar.text = ""
                        PageBarCapsule.on(model.presenter)?.clearSearch()
                        model.query = ""
                    } else {
                        model.toolFilter = .all
                    }
                }
                .inkBotBorderedButtonStyle()
                .accessibilityIdentifier("tools.reset-selection")
            }
            .listRowBackground(Color.clear)
            .inkBotMacEmptyPlacement()
            .inkBotMacListedEmptyState(above: 160)
        }
    }
}

struct ToolsetRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let toolset: Toolset
    let meta: String
    let busy: Bool
    let readOnly: Bool
    let toggle: (Bool) -> Void
    let open: () -> Void

    var body: some View {
        let wide = typeSize.isAccessibilitySize
        let layout = wide ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4))) : AnyLayout(HStackLayout(spacing: dp(12)))
        layout {
            Button(action: open) {
                HStack(spacing: dp(12)) {
                    ToolsetMark(toolset: toolset, size: SkillRowMetrics.icon)
                        .frame(width: SkillRowMetrics.slot).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SkillRowMetrics.lineGap) {
                        if busy || readOnly || !toolset.configured || DeviceWord.isMac {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: dp(8)) { title; status }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading, spacing: dp(InkBotSpacing.titleGap)) { title; status }
                            }
                        } else {
                            title
                        }
                        if DeviceWord.isMac, !toolset.directoryPurpose.isEmpty {
                            Text(toolset.directoryPurpose).font(SkillRowMetrics.summaryFont).foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(wide ? nil : SkillRowMetrics.compact ? 1 : 2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SettingsChevron()
                }
                .padding(.vertical, SkillRowMetrics.inset)
                .frame(minHeight: SkillRowMetrics.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityElement(children: .combine)
            .accessibilityHint(DeviceWord.isMac ? "" : toolset.directoryPurpose)
            .accessibilityIdentifier("toolset-row-\(toolset.name)")
            if !readOnly {
                let control = Toggle("Enabled", isOn: Binding(get: { toolset.enabled }, set: { toggle($0) }))
                    .tint(Color(uiColor: InkBotPalette.toggleOn))
                    .disabled(busy)
                    .accessibilityLabel(toolset.directoryTitle)
                    .accessibilityIdentifier("toolset-switch-\(toolset.name)")
                if wide {
                    control.padding(.bottom, dp(12))
                } else {
                    control.labelsHidden().inkBotMacRowSwitch()
                }
            }
        }
        .connectedRowInsets()
    }

    private var title: some View {
        Text(toolset.directoryTitle)
            .font(SkillRowMetrics.titleFont)
            .foregroundStyle(Color.inkBotLabel)
    }

    @ViewBuilder private var status: some View {
        let state = toolset.enabled ? String(localized: "Enabled") : String(localized: "Off")
        if busy {
            ProgressView().controlSize(.mini).accessibilityLabel("Saving…")
        } else if !toolset.configured {
            let setup = String(localized: "Needs Setup")
            Text(readOnly ? "\(state) · \(setup)" : setup)
                .font(Font.inkBot(.caption, weight: .medium)).foregroundStyle(Color.inkBotOrange)
        } else {
            Text(readOnly ? state : meta)
                .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
        }
    }
}

// MARK: - Tool page

@MainActor @Observable
final class ToolsetPageModel {
    let parent: CapabilitiesModel
    let name: String
    let profile: String
    let bot: String
    @ObservationIgnored weak var presenter: UIViewController?

    enum Setup { case loading, absent, failed, loaded(ToolsetConfig) }
    var setup: Setup = .loading
    var expanded: String?
    var selecting: String?
    var needsNous: String?
    var notice: String?
    var showAll = false
    var models: ToolModels?
    var settingModel: String?
    var backends: [TerminalBackend]?
    var backendsFailed = false
    var settingBackend: String?
    /// One-time install: nil idle, else its state.
    enum Install: Equatable { case running(String), done, failed }
    var install: Install?
    var keyBusy: String?
    /// Vision: this gateway lists a vision helper job, so "Choose Vision Model" has somewhere to go.
    var hasVisionTask = false

    init(parent: CapabilitiesModel, toolset: Toolset) {
        self.parent = parent
        name = toolset.name
        profile = parent.profile
        bot = parent.botName
    }

    var store: CapabilitiesStore? { parent.isMarketAccount && parent.profile == profile ? parent.store : nil }
    var readOnly: Bool { !parent.canEditTools || parent.profile != profile }
    var readOnlyReason: String {
        if !parent.isConnected { return String(localized: "Waiting for your gateway…") }
        if parent.refreshFailed == .tools { return String(localized: "Couldn’t refresh. Showing the last list.") }
        return String(localized: "This gateway is read-only.")
    }
    /// The live row (the list flips it), or nil once the bot changed underneath the page.
    var toolset: Toolset? { parent.isMarketAccount && parent.profile == profile ? parent.toolsets?.first { $0.name == name } : nil }
    var config: ToolsetConfig? { if case .loaded(let config) = setup { return config } else { return nil } }
    var expandedProvider: ToolProvider? {
        guard let config else { return nil }
        return config.providers.first { $0.name == expanded } ?? config.providers.first(where: \.isActive) ?? config.providers.first
    }

    func load() async {
        guard parent.isConnected else { return }
        guard let store else {
            if config == nil { setup = .failed }
            return
        }
        if case .failed = setup { setup = .loading }
        do {
            if let config = try await store.toolsetConfig(name, profile: profile) {
                setup = .loaded(config)
                if expanded == nil { expanded = (config.providers.first(where: \.isActive) ?? config.providers.first)?.name }
                await loadModels()
            } else {
                setup = .absent
            }
        } catch {
            if config == nil { setup = .failed; AppLog.note("capabilities", "toolset \(name) config load failed: \(CapabilitiesStore.detail(error))") }
        }
        if name == "terminal" { await loadBackends() }
    }

    func loadModels() async {
        guard let store, let provider = expandedProvider else { models = nil; return }
        let loaded = try? await store.toolModels(name, provider: provider.name, profile: profile)
        guard self.store === store, expandedProvider?.name == provider.name else { return }
        models = loaded
    }

    func loadBackends() async {
        guard let store else { return }
        do { backends = try await store.terminalBackends(profile); backendsFailed = false }
        catch { if backends == nil { backendsFailed = !CapabilitiesStore.isNotFound(error) } }
    }

    func expand(_ provider: ToolProvider) {
        expanded = provider.name
        models = nil
        Task { await loadModels() }
    }

    func select(_ provider: ToolProvider, capability: String? = nil) {
        guard let store, selecting == nil, !readOnly else { return }
        Haptics.play(.selection)
        selecting = provider.name
        expanded = provider.name
        let start = ContinuousClock.now
        Task {
            defer { selecting = nil }
            do {
                let nous = try await store.selectProvider(name, provider: provider.name, capability: capability, profile: profile)
                needsNous = nous ? provider.name : nil
                await load()
                await parent.reloadTools()
                AppLog.trace("capabilities", "toolset \(name) select \(provider.name) ok in \(AppLog.ms(since: start)) ms, needsNous=\(nous)")
            } catch {
                AppLog.note("capabilities", "toolset \(name) select \(provider.name) failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
                FailureAlert.present(title: String(localized: "Couldn’t Select \(provider.name)"), reason: CapabilitiesStore.detail(error), detail: "\(error)", from: presenter)
            }
        }
    }

    func saveKey(_ key: String, value: String) async -> Bool {
        guard !readOnly, let store else { return false }
        keyBusy = key
        defer { keyBusy = nil }
        let start = ContinuousClock.now
        do {
            try await store.setEnv(key, value: value, profile: profile)
            await load()
            await parent.reloadTools()
            AppLog.trace("capabilities", "tool key \(key) saved in \(AppLog.ms(since: start)) ms")
            return true
        } catch {
            AppLog.note("capabilities", "tool key \(key) save failed after \(AppLog.ms(since: start)) ms: \(type(of: error))")
            FailureAlert.present(title: String(localized: "Couldn’t Save the Key"), reason: CapabilitiesStore.detail(error), from: presenter)
            return false
        }
    }

    func removeKey(_ key: String) {
        guard !readOnly, let store else { return }
        TextPrompt.confirm(title: String(localized: "Remove \(key)?"), message: String(localized: "\(bot) loses this key."), action: String(localized: "Remove"), from: presenter) { [self] in
            guard !readOnly else { return }
            keyBusy = key
            let start = ContinuousClock.now
            Task {
                defer { keyBusy = nil }
                do {
                    try await store.deleteEnv(key, profile: profile)
                    Haptics.play(.success)   // as Settings › Keys' Remove
                    await load()
                    await parent.reloadTools()
                    AppLog.trace("capabilities", "tool key \(key) removed in \(AppLog.ms(since: start)) ms")
                } catch {
                    AppLog.note("capabilities", "tool key \(key) remove failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
                    FailureAlert.present(title: String(localized: "Couldn’t Remove \(key)"), reason: CapabilitiesStore.detail(error), from: presenter)
                }
            }
        }
    }

    func runSetup(_ key: String) {
        guard let store, install == nil || install == .done || install == .failed, !readOnly else { return }
        install = .running("")
        let start = ContinuousClock.now
        AppLog.trace("capabilities", "toolset \(name) setup \(key) started")
        Task {
            var last: ActionStatus?
            do {
                for try await status in store.postSetup(name, key: key, profile: profile) {
                    last = status
                    let line = status.lines.last.map { McpEntryMask.phone.text(String($0.prefix(300))) } ?? ""
                    install = .running(line)
                }
            } catch {
                install = .failed
                Haptics.play(.error)
                AppLog.note("capabilities", "toolset \(name) setup \(key) failed after \(AppLog.ms(since: start)) ms: \(type(of: error))")
                return
            }
            if last?.exitCode == 0 {
                install = .done
                Haptics.play(.success)
                await load()
                await parent.reloadTools()
                AppLog.trace("capabilities", "toolset \(name) setup \(key) ok in \(AppLog.ms(since: start)) ms")
            } else {
                install = .failed
                Haptics.play(.error)
                AppLog.note("capabilities", "toolset \(name) setup \(key) ended with exit code \(last?.exitCode.map(String.init) ?? "none") after \(AppLog.ms(since: start)) ms")
            }
        }
    }

    func setModel(_ model: ToolModel) {
        guard let store, let models, settingModel == nil, !readOnly else { return }
        Haptics.play(.selection)
        settingModel = model.id
        let start = ContinuousClock.now
        Task {
            defer { settingModel = nil }
            do {
                try await store.setToolModel(name, model: model.id, provider: models.provider, profile: profile)
                self.models?.current = model.id
                flash(String(localized: "\(model.display) applies to new chats."))
                AppLog.trace("capabilities", "toolset \(name) model set in \(AppLog.ms(since: start)) ms")
            } catch {
                AppLog.note("capabilities", "toolset \(name) model set failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
                FailureAlert.present(title: String(localized: "Couldn’t Select \(model.display)"), reason: CapabilitiesStore.detail(error), from: presenter)
            }
        }
    }

    func pick(_ backend: TerminalBackend) {
        guard !backend.active, !readOnly else { return }
        if backend.isReady { setBackend(backend); return }
        let rest = "Chats that start after this change will have no terminal or file tools until setup is finished."
        TextPrompt.confirm(title: String(localized: "Select \(backend.label) Anyway?"),
                           message: backend.detail.isEmpty ? "This backend isn’t set up yet. \(rest)" : "\(backend.detail) \(rest)",
                           action: "Select Anyway", from: presenter) { [self] in setBackend(backend) }
    }

    func setBackend(_ backend: TerminalBackend) {
        guard !readOnly, let store, settingBackend == nil else { return }
        Haptics.play(.selection)   // a pick among the rows, as `select` and `setModel`
        settingBackend = backend.name
        let start = ContinuousClock.now
        Task {
            defer { settingBackend = nil }
            do {
                try await store.setTerminalBackend(backend.name, profile: profile)
                await loadBackends()
                flash(backend.name == "local" ? String(localized: "Terminal commands now run locally. Applies to new chats.")
                      : String(localized: "Terminal commands now run via \(backend.label). Applies to new chats."))
                AppLog.trace("capabilities", "terminal backend set to \(backend.name) in \(AppLog.ms(since: start)) ms")
            } catch {
                AppLog.note("capabilities", "terminal backend set to \(backend.name) failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
                FailureAlert.present(title: String(localized: "Couldn’t Select \(backend.label)"), reason: CapabilitiesStore.detail(error), from: presenter)
            }
        }
    }

    func flash(_ text: String) {
        notice = text
        InkBotAnnounce.say(text)
        Task {
            try? await Task.sleep(for: .seconds(4))
            if notice == text { notice = nil }
        }
    }
}

final class ToolsetPageController: UIHostingController<InkBotScaledRoot<ToolsetPageView>> {
    let page: ToolsetPageModel

    init(model: CapabilitiesModel, toolset: Toolset, router: SettingsRouter) {
        page = ToolsetPageModel(parent: model, toolset: toolset)
        super.init(rootView: InkBotScaledRoot(ToolsetPageView(page: page, router: router)))
        title = toolset.directoryTitle
        navigationItem.largeTitleDisplayMode = .never
        page.presenter = self
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await page.load() }
    }
}

struct ToolsetPageView: View {
    @Bindable var page: ToolsetPageModel
    let router: SettingsRouter
    @State private var editing: ToolEnvVar?

    var body: some View {
        List { Group {
            if let toolset = page.toolset {
                overview(toolset)
                if let notice = page.notice {
                    Section { NoticeRow(text: notice, symbol: "checkmark.circle.fill").accessibilityIdentifier("toolset-notice") }
                }
                if page.parent.isConnected {
                    ToolsetSetupSections(page: page, toolset: toolset, router: router, editing: $editing)
                }
                tools(toolset)
            } else {
                Section { Text("This tool isn’t on \(page.bot) any more.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()   // [desktoplook] the page follows the skin
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("toolset-page")
        .inkBotMacForm(settings: page.parent.settingsPage)   // [macpass-settings2] the list's column, not the pane's width
        .onChange(of: page.parent.isConnected) { _, connected in
            if connected, page.toolset != nil { Task { await page.load() } }
        }
        .sheet(item: $editing) { variable in
            SecretEntrySheet(title: variable.prompt, name: variable.key, isSet: variable.isSet, placeholder: variable.placeholder,
                             save: { await page.saveKey(variable.key, value: $0) },
                             remove: variable.isSet ? { page.removeKey(variable.key) } : nil,
                             blockedReason: page.readOnly ? page.readOnlyReason : nil)
        }
    }

    @ViewBuilder private func overview(_ toolset: Toolset) -> some View {
        let busy = page.parent.toolToggling.contains(toolset.name)
        let state = toolset.enabled ? String(localized: "Enabled") : String(localized: "Off")
        Section {
            ConnectorAppHero(title: toolset.directoryTitle, category: page.parent.toolMeta(toolset),
                             status: busy ? String(localized: "Saving…") : state,
                             purpose: toolset.directoryPurpose, statusID: "toolset-status") {
                ToolsetMark(toolset: toolset, size: Theme.isDesktop ? 48 : 60)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        Section {
            if page.parent.isConnected && page.parent.refreshFailed == .tools {
                InkBotResponsiveRow {
                    Text(page.readOnlyReason).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                } trailing: {
                    InkBotAsyncButton(String(localized: "Try Again"), role: .secondary, loadingTitle: String(localized: "Refreshing…")) {
                        await page.parent.reloadTools()
                    }
                }
            } else if page.readOnly {
                Label(page.readOnlyReason, systemImage: page.parent.isConnected ? "lock" : "wifi.slash")
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            } else {
                Toggle("Enable for \(page.bot)", isOn: Binding(get: { toolset.enabled }, set: { page.parent.setToolset(toolset, enabled: $0) }))
                    .tint(Color(uiColor: InkBotPalette.toggleOn))
                    .disabled(busy)
                    .accessibilityIdentifier("toolset-page-switch")
            }
        } footer: {
            InkBotSectionFooter {
                if !toolset.configured && page.parent.isConnected {
                    Label("Needs Setup", systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color.inkBotOrange)
                        .accessibilityIdentifier("toolset-needs-keys")
                } else if !page.readOnly {
                    Text("Changes apply to new chats.")
                }
            }
        }
    }

    @ViewBuilder private func tools(_ toolset: Toolset) -> some View {
        let sorted = toolset.tools.sorted { a, b in
            let ca = page.parent.toolUsage?[a] ?? 0, cb = page.parent.toolUsage?[b] ?? 0
            return ca != cb ? ca > cb : a < b
        }
        if !sorted.isEmpty {
            Section {
                ForEach(page.showAll ? sorted : Array(sorted.prefix(30)), id: \.self) { tool in
                    HStack {
                        Text(tool).font(Font.inkBotMono(.caption)).foregroundStyle(Color.inkBotLabel)
                        Spacer(minLength: 12)
                        if let count = page.parent.toolUsage?[tool], count > 0 {
                            Text("×\(Toolset.compact(count))").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        }
                    }
                }
                if sorted.count > 30, !page.showAll {
                    Button("Show All \(sorted.count)") { page.showAll = true }
                }
            } header: { InkBotSectionLabel {
                Text(sorted.count == 1 ? String(localized: "1 tool") : String(localized: "\(sorted.count) tools"))
            } }
        }
    }
}

/// A key editor: a secure field with Paste, Save, and Remove when one is stored. The value is never prefilled, logged
/// or kept after the sheet closes (owner rule: the owner pastes keys; nothing types them).
struct SecretEntrySheet: View {
    let title: String
    let name: String
    let isSet: Bool
    var placeholder: String?
    let save: (String) async -> Bool
    var remove: (() -> Void)?
    var blockedReason: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    HStack(spacing: dp(12)) {
                        SecureField(placeholder ?? (isSet ? String(localized: "Enter a new value") : String(localized: "Paste the key")), text: $value)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("secret.field")
                        Button("Paste") { if let text = UIPasteboard.general.string { value = text.trimmingCharacters(in: .whitespacesAndNewlines) } }
                            .inkBotBorderedButtonStyle()
                            .accessibilityIdentifier("secret.paste")
                    }
                } header: { InkBotSectionLabel {
                    Text(name)
                } } footer: { InkBotSectionFooter {
                    Text(isSet ? "A value is stored on \(HostWord.phrase). Saving replaces it." : "Stored on \(HostWord.phrase) for this bot.")
                        .foregroundStyle(Color(uiColor: InkBotPalette.glassInk2))   // [glass-audit] strong ink on the glass
                } }
                .inkBotSheetRows()
                if let blockedReason {
                    Section { Text(blockedReason).foregroundStyle(Color.inkBotLabel2) }
                        .inkBotSheetRows()
                } else if isSet, let remove {
                    Section {
                        Button("Remove", role: .destructive) { dismiss(); remove() }.accessibilityIdentifier("secret.remove")
                    }
                    .inkBotSheetRows()
                }
            }.inkBotMacSettingsRowInsets() }
            .inkBotSettingsSpacing()
            .inkBotGroupedPage()   // [desktoplook] the page follows the skin
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // [ui-sizing 2026-11-09] Between Cancel and Save a key's name ("Brave Search API Key") was cut to
                // "Brave Search API…" on a 375 pt phone: the title shrinks to fit before it is cut.
                ToolbarItem(placement: .principal) {
                    Text(title).font(Font.inkBot(.headline)).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? String(localized: "Saving…") : String(localized: "Save")) {
                        saving = true
                        Task {
                            let ok = await save(value)
                            saving = false
                            if ok { value = ""; dismiss() }
                        }
                    }
                    .keyboardShortcut(.return, modifiers: .command)   // ⌘Return saves, as in New Job
                    .disabled(blockedReason != nil || value.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                    .accessibilityIdentifier("secret.save")
                }
            }
        }
        .inkBotGlassSheetPage()   // [glass-audit] half height on Liquid Glass, as every other key and prompt sheet
        .presentationDetents([.medium, .large])
    }
}
