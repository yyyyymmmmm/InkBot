// Capabilities › Connectors (docs/spec/3x-capabilities.md §5): the list, and a page per connector with its status,
// sign-in, its tools (a draft saved as tool rules) and Advanced.

import SwiftUI
import UIKit

// [directory] The tab's sections (ConnectorsSections) live in ConnectorDirectory.swift.

struct ConnectorRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let server: McpServer
    var title: String? = nil   // [directory] the catalog's name for it ("Linear"), else the config key
    var entry: McpCatalogEntry? = nil
    var fromCache = false
    var checking = false
    let busy: Bool
    let readOnly: Bool
    let toggle: (Bool) -> Void
    let open: () -> Void

    /// A plugin's connector is switched with its plugin, not here.
    private var viaPlugin: Bool { server.source == "plugin" }

    /// On a healthy connector the dot stands for “Connected”. VoiceOver still
    /// hears the state, even if the visible text is just the tool count.
    static func words(_ server: McpServer) -> String { status(server, spoken: true) }
    static func shownWords(_ server: McpServer) -> String { status(server, spoken: false) }

    private static func status(_ server: McpServer, spoken: Bool) -> String {
        let line: String
        if !server.enabled {
            line = String(localized: "Off")
        } else if ServerIssues.kind(of: server) == .needsAuth {
            line = String(localized: "Needs sign-in")
        } else {
            switch server.status {
            case "connected":
                let count = server.tools ?? 0
                let tools = count == 1 ? String(localized: "1 tool") : String(localized: "\(count) tools")
                line = spoken ? String(localized: "Connected · \(tools)") : tools
            case "connecting": line = String(localized: "Connecting…")
            case "failed": line = String(localized: "Couldn’t connect")
            case "disabled": line = String(localized: "Off")
            case "lazy": line = String(localized: "Starts when needed")
            default: line = String(localized: "Not started")
            }
        }
        return server.source == "plugin" ? line + " · " + String(localized: "Plugin") : line
    }

    private var subtitle: String {
        if fromCache { return String(localized: "Last saved · Not verified") }
        if ServerIssues.kind(of: server) != nil || server.status == "connecting" { return Self.shownWords(server) }
        if DeviceWord.isMac, let purpose = McpCatalog.purpose(for: server.name) ?? entry?.purpose ?? server.description,
           !purpose.isEmpty { return purpose }
        if checking, server.enabled, server.status == nil { return String(localized: "Checking…") }
        return Self.shownWords(server)
    }

    var body: some View {
        let switchable = !fromCache && !readOnly && !viaPlugin
        let stacked = typeSize.isAccessibilitySize && switchable
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(4))) : AnyLayout(HStackLayout(spacing: dp(12)))
        layout {
            Button(action: open) {
                ConnectedAppLabel(title: title ?? server.name, subtitle: subtitle,
                                  tone: fromCache ? .quiet : ConnectorTone.of(server)) {
                    CatalogLogo(server: server, entry: entry, size: SkillRowMetrics.icon)
                }
            }
            .buttonStyle(InkBotPressStyle.card)
            .accessibilityElement(children: .combine)
            .accessibilityValue(fromCache || subtitle == Self.words(server) ? "" : Self.words(server))
            .accessibilityIdentifier("connector-row-\(server.name)")
            if switchable {
                let control = Toggle("Enabled", isOn: Binding(get: { server.enabled }, set: { toggle($0) }))
                    .tint(Color(uiColor: InkBotPalette.toggleOn))
                    .disabled(busy)
                    .accessibilityLabel(title ?? server.name)
                    .accessibilityIdentifier("mcp-switch-\(server.name)")
                if stacked {
                    control.padding(.bottom, dp(12))
                } else {
                    control.labelsHidden().inkBotMacRowSwitch()
                }
            }
        }
        .connectedRowInsets()
    }
}

/// The name and chevron navigate together. A trailing switch is a sibling control,
/// so opening a connector can never also change the agent's access.
struct ConnectedAppLabel<Logo: View>: View {
    let title: String
    let subtitle: String
    let tone: ConnectorTone
    var statuses: [ConnectedAppRowStatus] = []
    @ViewBuilder var logo: () -> Logo
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: SkillRowMetrics.gap) {
            logo().frame(width: SkillRowMetrics.slot).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SkillRowMetrics.lineGap) {
                let singleStatus = !DeviceWord.isMac && statuses.count == 1 && subtitle.isEmpty ? statuses.first : nil
                let inlineValue = DeviceWord.isMac ? nil : (singleStatus?.text ?? subtitle)
                InkBotFormRow(value: inlineValue, valueColor: singleStatus?.color ?? tone.words) {
                    Text(title)
                        .font(SkillRowMetrics.titleFont)
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                if DeviceWord.isMac, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SkillRowMetrics.summaryFont)
                        .foregroundStyle(tone.words)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : SkillRowMetrics.compact && !tone.isTrouble ? 1 : 2)
                }
                ForEach(singleStatus == nil ? statuses : []) { status in
                    if let symbol = status.symbol {
                        Label(status.text, systemImage: symbol)
                            .labelStyle(.titleAndIcon)
                            .font(Font.inkBot(.caption, weight: .medium)).foregroundStyle(status.color)
                    } else {
                        Text(status.text).font(Font.inkBot(.caption)).foregroundStyle(status.color)
                    }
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
}

struct ConnectedAppRowStatus: Identifiable {
    let text: String
    let color: Color
    var symbol: String? = nil

    var id: String { text }
}

extension View {
    @MainActor @ViewBuilder func connectedRowInsets() -> some View {
        if Theme.isDesktop {
            self
        } else {
            let leading = SkillRowMetrics.slot + SkillRowMetrics.gap
            let inset = dp(SettingsListMetrics.rowInset)
            self.alignmentGuide(.listRowSeparatorLeading) { _ in leading }
                .alignmentGuide(.listRowSeparatorTrailing) { $0.width + inset }
        }
    }
}

struct ConnectorGroupHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
            Text(title)
                .font(Font.inkBot(.subheadline, weight: .semibold))
                .foregroundStyle(Color.inkBotLabel)
            Spacer(minLength: 0)
            Text("\(count) total")
                .font(Font.inkBot(.footnote))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
                .monospacedDigit()
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Both gateways cache summaries, never credentials or permission rules.
struct CachedConnectorSections<Logo: View>: View {
    let title: String
    let agent: String
    let purpose: String
    let examples: [String]
    @ViewBuilder var logo: () -> Logo

    var body: some View {
        Section {
            ConnectorAppHero(title: title, category: agent, status: String(localized: "Last saved · Not verified"),
                             purpose: purpose, logo: logo)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
        Section {
            Label("This saved preview is read-only until the connection is verified.", systemImage: "lock")
                .font(Font.inkBot(.subheadline))
                .foregroundStyle(Color.inkBotLabel2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("connectors.cached")
        }
        if !examples.isEmpty {
            Section {
                ForEach(examples.prefix(2), id: \.self) { example in
                    Text(example).font(Font.inkBot(.subheadline))
                }
            } header: { InkBotSectionLabel { Text("Try asking") } }
        }
    }
}

// MARK: - Page model

@MainActor @Observable
final class ConnectorPageModel {
    let parent: CapabilitiesModel
    let name: String
    let profile: String
    let bot: String
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored var onGone: (() -> Void)?

    enum ToolsState: Equatable { case idle, reading, failed, loaded }
    var toolsState = ToolsState.idle
    var tools: [McpTool] = []
    /// The saved entry's rules (nil until read) and the draft of names switched off.
    var entry: JSONValue?
    var entryRead = false
    var redacted = false
    var savedOff: Set<String> = []
    var draftOff: Set<String> = []
    /// Each tool's level (`Always allow`, `Auto-review`, `Needs approval`, `Blocked`): the saved one and the draft.
    var savedPermissions: [String: McpToolPermission] = [:]
    var draftPermissions: [String: McpToolPermission] = [:]
    /// The level a tool had before it was switched off in this draft: switching it back on brings that back.
    var lastEnabledPermission: [String: McpToolPermission] = [:]
    var permissionFilter: McpToolPermission? = nil
    /// Whether this computer's add-on enforces the asking levels (`CapabilitiesStore.addOnEnforcesToolLevels`).
    /// While it doesn't, the page offers on and off only: a level nobody enforces would be a promise the app
    /// can't keep. Levels already stored are left as they are.
    var levels = false
    /// False when that computer's Hermes is too old to ask: a tool set to ask is refused there, and the page says so.
    var levelsCanAsk = true
    private(set) var removing = false
    var saving = false
    var checking = false
    var signingIn = false
    var probeError: String?
    var needsAuthProbe = false
    var search = ""
    /// Kept on screen when a save lost the connector, so the owner can read what it was (§5.5-b step 5).
    var lostEntry: JSONValue?
    /// Back was tapped while a Save was on its way: the page leaves when the gateway has answered (3x §17.5 f).
    @ObservationIgnored var leaveAfterSave = false
    @ObservationIgnored var onSaved: (() -> Void)?
    /// The draft or a save changed: the page re-reads whether swipe-back is allowed.
    @ObservationIgnored var lockChanged: (() -> Void)?
    @ObservationIgnored private var signIn: McpSignIn?
    private let originalStore: CapabilitiesStore?
    @ObservationIgnored private var pendingInstallation: McpCatalogEntry?
    var suggestion: String?
    var showConnected = false

    init(parent: CapabilitiesModel, server: McpServer, installed: McpCatalogEntry? = nil, suggestion: String? = nil) {
        self.parent = parent
        name = server.name
        profile = parent.profile
        bot = parent.botName
        originalStore = parent.store
        pendingInstallation = installed
        self.suggestion = suggestion
    }

    private var sameAgent: Bool { parent.store === originalStore && parent.profile == profile }
    var store: CapabilitiesStore? { sameAgent ? parent.store : nil }
    var server: McpServer? { sameAgent ? parent.servers?.first { $0.name == name } : nil }
    var isPlugin: Bool { server?.source == "plugin" }
    var isSavedPreview: Bool { parent.serversFromCache || parent.serversError != nil }
    var readOnly: Bool { parent.readOnly || isSavedPreview || !parent.isConnected || store == nil }
    var canEditTools: Bool { !isPlugin && !readOnly && !redacted && entry != nil }
    var dirty: Bool { draftOff != savedOff || draftPermissions != savedPermissions }

    enum Status { case ok, probing, off, needsAuth, error, unknown }
    var status: Status {
        guard let server else { return .unknown }
        if !server.enabled { return .off }
        if needsAuthProbe { return .needsAuth }
        // Public Shop tools can be probed without a token. Personal tools still require an explicit sign-in.
        if ServerIssues.kind(of: server) == .needsAuth { return .needsAuth }
        if toolsState == .failed { return .error }
        switch server.status {
        case "connected": return .ok
        case "connecting": return toolsState == .loaded ? .ok : .probing
        case "failed": return .error
        default: return toolsState == .loaded ? .ok : .unknown
        }
    }

    /// True when the server connected anonymously for public tools (e.g. Shop Pay catalog search) and has no saved OAuth token yet.
    var needsOptionalSignIn: Bool {
        guard let server else { return false }
        return status == .ok && McpCatalog.supportsOptionalSignIn(server.name, url: server.url) && server.oauthTokensPresent != true
    }

    /// `canAuthenticate`: a URL server without custom headers, signed in with OAuth (or with no sign-in set, when it asks).
    var canAuthenticate: Bool {
        guard let server, confirmedEnabled, !isPlugin, !readOnly, server.url != nil || server.transport == "http", !server.hasHeaders else { return false }
        if server.auth == "oauth" {
            return status == .needsAuth || status == .error || needsOptionalSignIn
        }
        return (server.auth ?? "").isEmpty && status == .needsAuth
    }

    var canTryInChat: Bool {
        active && !readOnly && confirmedEnabled && status == .ok && !signingIn && !checking && !removing && !dirty && !saving
    }

    var reason: String? {
        guard let server else { return nil }
        switch status {
        case .off: return String(localized: "Turn it on to read the tools it brings.")
        case .needsAuth: return String(localized: "Installed for \(bot). Finish signing in to use this connector.")
        case .ok where needsOptionalSignIn:
            return String(localized: "Catalog search works without signing in. Sign in to your Shop account for saved addresses, Shop Pay checkout, and order tracking.")
        case .error: return ConnectorTitle.failureDetail(probeError ?? "", hasCommand: server.command != nil || server.transport == "stdio",
                                                         hasURL: server.url != nil || server.transport == "http")
        default: return nil
        }
    }

    var confirmedEnabled: Bool {
        server?.enabled == true && !parent.mcpToggling.contains(name)
    }

    @ObservationIgnored private var probeGeneration = 0
    @ObservationIgnored private var probeTask: Task<Void, Never>?

    private(set) var desiredEnabled: Bool?
    private var active = true
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var appearance = 0

    /// The directory stops its reconnect timer while a detail is visible.
    /// Keep the saved entry untouched until this agent's server list is verified.
    func verifySavedPreview() async {
        guard sameAgent, isSavedPreview, parent.isConnected, !parent.serversLoading else { return }
        await parent.reloadServers()
    }

    func appear() {
        guard sameAgent, !isSavedPreview else { return }
        active = true
        appearance &+= 1
        let generation = appearance
        Task {
            guard generation == appearance else { return }
            await readLevels()
            guard !Task.isCancelled, generation == appearance else { return }
            await readEntry()
            guard !Task.isCancelled, generation == appearance else { return }
            if confirmedEnabled && toolsState == .idle { await readTools() }
            guard !Task.isCancelled, generation == appearance else { return }
            continueInstallation()
        }
    }

    func didAppear() {
        visible = true
        continueInstallation()
    }

    func willDisappear() {
        visible = false
        pendingInstallation = nil
    }

    /// A catalog confirmation authorizes one browser launch. A later visit or a cancelled sign-in always waits
    /// for a new tap. Older gateways may only disclose the need for sign-in when the tool probe completes.
    private func continueInstallation() {
        guard let installed = pendingInstallation, active, visible, let presenter, presenter.viewIfLoaded?.window != nil,
              presenter.navigationController?.topViewController === presenter, presenter.presentedViewController == nil else { return }
        guard !readOnly, confirmedEnabled, !isPlugin, let server, installed.name == server.name,
              installed.url == nil || installed.url == server.url else {
            pendingInstallation = nil
            return
        }
        if installed.needsSignIn, !McpCatalog.supportsOptionalSignIn(name, url: server.url),
           server.oauthTokensPresent != true {
            if server.auth == "oauth" && !server.hasHeaders { needsAuthProbe = true }
            if canAuthenticate {
                pendingInstallation = nil
                startSignIn()
                return
            }
        }
        if canTryInChat {
            pendingInstallation = nil
            Haptics.play(.success)
            showConnected = true
        } else if toolsState == .failed || status == .needsAuth {
            pendingInstallation = nil
        }
    }

    private func readLevels() async {
        #if DEBUG
        // Simulator and UI tests: `-InkBotDebugToolLevels YES` shows the levels without an add-on behind them.
        if UserDefaults.standard.bool(forKey: "InkBotDebugToolLevels") { levels = true; return }
        #endif
        guard let store, !isPlugin else { return }
        let generation = appearance
        let answer = await store.addOnToolLevels()
        guard !Task.isCancelled, generation == appearance else { return }
        levels = answer.enforced
        levelsCanAsk = answer.asks
        if !answer.enforced { permissionFilter = nil }
    }

    func disappear() {
        active = false
        pendingInstallation = nil
        showConnected = false
        appearance &+= 1
        invalidateProbe()
        cancelSignIn()
    }

    private func invalidateProbe() {
        probeGeneration &+= 1
        probeTask?.cancel()
        if toolsState == .reading { toolsState = .idle }
        probeTask = nil
    }

    private func cancelSignIn() {
        signIn?.cancel()
        signIn = nil
        signingIn = false
    }

    func readEntry() async {
        let generation = appearance
        guard let store, !isPlugin else { entryRead = true; return }
        do {
            let value = try await store.mcpEntry(name, profile: profile)
            guard !Task.isCancelled, generation == appearance else { return }
            entry = value
            redacted = value.map(McpToolFilter.looksRedacted) ?? false
            entryRead = true
            applyRules()
        } catch {
            guard !Task.isCancelled, generation == appearance else { return }
            entryRead = true
        }
    }

    private func applyRules() {
        let names = tools.map(\.name)
        let perms = McpToolFilter.permissions(entry, discovered: names)
        let off = Set(names.filter { perms[$0] == .blocked })
        let wasDirty = dirty
        savedOff = off
        savedPermissions = perms
        if !wasDirty {
            draftOff = off
            draftPermissions = perms
        }
    }

    func readTools(refresh: Bool = false) async {
        guard !Task.isCancelled, active, let store, parent.isConnected, !isSavedPreview, confirmedEnabled, !signingIn,
              refresh || status != .needsAuth, toolsState != .reading else { return }
        let generation = probeGeneration
        toolsState = .reading
        let task = Task { await self.probe(store, generation: generation, refresh: refresh) }
        probeTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        if generation == probeGeneration {
            probeTask = nil
            if toolsState == .reading { toolsState = .idle }
        }
    }

    private func probe(_ store: CapabilitiesStore, generation: Int, refresh: Bool) async {
        guard !Task.isCancelled, generation == probeGeneration, confirmedEnabled else { return }
        let start = ContinuousClock.now
        do {
            let probe = try await store.mcpTest(name, profile: profile, refresh: refresh)
            guard !Task.isCancelled, generation == probeGeneration, confirmedEnabled else { return }
            if probe.needsSignIn {
                needsAuthProbe = true; toolsState = .idle
                AppLog.trace("connect", "connector \(name) probe: needs auth")
                return
            }
            needsAuthProbe = false
            if probe.ok {
                tools = probe.tools
                probeError = nil
                toolsState = .loaded
                applyRules()
                ServerIssues.shared.clear(profile: profile, name: name)
                AppLog.trace("connect", "connector \(name) probe ok in \(AppLog.ms(since: start)) ms: \(probe.tools.count) tools")
            } else {
                probeError = probe.error
                toolsState = .failed
                AppLog.note("connect", "connector \(name) probe failed in \(AppLog.ms(since: start)) ms: \(probe.error ?? "")")
            }
        } catch {
            guard !Task.isCancelled, generation == probeGeneration, confirmedEnabled else { return }
            probeError = CapabilitiesStore.detail(error)
            toolsState = .failed
            AppLog.note("connect", "connector \(name) probe errored after \(AppLog.ms(since: start)) ms: \(probeError ?? "")")
        }
    }

    /// "Try Again" / "Check Now": probe, then re-read the status.
    func check() {
        guard !checking, !dirty, !saving, !removing, !signingIn, confirmedEnabled else { return }
        checking = true
        let generation = probeGeneration
        Task {
            defer { checking = false }
            guard generation == probeGeneration else { return }
            await readTools(refresh: true)
            guard !Task.isCancelled, generation == probeGeneration, confirmedEnabled else { return }
            await parent.reloadServers()
        }
    }

    // Keep the switch responsive, but serialize writes. Only the final acknowledged
    // state can start discovery, even if SwiftUI never rendered the intermediate off.
    func setEnabled(_ on: Bool) {
        guard server != nil, let service = parent.service, !isPlugin, !readOnly, !dirty, !saving, !removing,
              desiredEnabled != nil || !parent.mcpToggling.contains(name) else { return }
        Haptics.play(.selection)
        pendingInstallation = nil
        showConnected = false
        let writing = desiredEnabled != nil
        desiredEnabled = on
        invalidateProbe()
        cancelSignIn()
        if !on {
            ServerIssues.shared.clear(profile: profile, name: name)
            tools = []; toolsState = .idle; needsAuthProbe = false
        }
        guard !writing else { return }
        parent.mcpToggling.insert(name)
        Task { [self] in
            while let target = desiredEnabled, parent.profile == profile {
                do {
                    try await service.setMcp(name, enabled: target, profile: profile)
                    if parent.profile == profile, let index = parent.servers?.firstIndex(where: { $0.name == name }) {
                        parent.servers?[index].enabled = target
                    }
                } catch {
                    guard desiredEnabled == target else { continue }
                    if active, parent.profile == profile {
                        FailureAlert.present(title: String(localized: "Couldn’t Change \(name)"), reason: CapabilitiesStore.detail(error),
                                             detail: "\(error)", from: presenter) { [weak self] in self?.setEnabled(target) }
                    }
                    break
                }
                guard desiredEnabled == target, parent.profile == profile else { continue }
                await parent.reloadServers()
                if desiredEnabled == target { break }
            }
            desiredEnabled = nil
            parent.mcpToggling.remove(name)
            if active, confirmedEnabled, toolsState == .idle { await readTools() }
        }
    }

    func startSignIn() {
        guard active, let store, canAuthenticate, !signingIn, !checking, !removing, !saving, !dirty else { return }
        pendingInstallation = nil
        invalidateProbe()
        signingIn = true
        let flow = McpSignIn(store: store)
        signIn = flow
        let start = ContinuousClock.now
        AppLog.trace("connect", "connector \(name) sign-in started")
        Task {
            guard signIn === flow else { return }
            guard active, self.store === store, canAuthenticate else { cancelSignIn(); return }
            let outcome = await flow.run(server: name, profile: profile, serverURL: server?.url, window: presenter?.view.window)
            guard signIn === flow else { return }
            defer { if signIn === flow { cancelSignIn() } }
            guard !Task.isCancelled, active, self.store === store, !readOnly, confirmedEnabled else { return }
            switch outcome {
            case .signedIn:
                AppLog.trace("connect", "connector \(name) sign-in ok in \(AppLog.ms(since: start)) ms")
                needsAuthProbe = false
                ServerIssues.shared.clear(profile: profile, name: name)
                invalidateProbe()
                toolsState = .idle
                let generation = probeGeneration
                await store.reloadMcp()
                guard !Task.isCancelled, generation == probeGeneration, self.store === store, !readOnly, confirmedEnabled else { return }
                await parent.reloadServers()
                guard !Task.isCancelled, generation == probeGeneration, self.store === store, !readOnly, confirmedEnabled else { return }
                // End the browser flow, but don't make chat or another sign-in available during the live probe.
                checking = true
                cancelSignIn()
                await readTools(refresh: true)
                checking = false
                guard !Task.isCancelled, generation == probeGeneration, toolsState == .loaded, canTryInChat,
                      let presenter, presenter.navigationController?.topViewController === presenter else { return }
                Haptics.play(.success)
                showConnected = true
            case .cancelled:
                AppLog.trace("connect", "connector \(name) sign-in cancelled after \(AppLog.ms(since: start)) ms")
            case .failed(let reason):
                AppLog.note("connect", "connector \(name) sign-in failed after \(AppLog.ms(since: start)) ms")
                FailureAlert.present(title: String(localized: "Couldn’t Sign In to \(name)"), reason: McpEntryMask.phone.text(reason), from: presenter)
            }
        }
    }

    // MARK: Tool rules & per-tool levels (a draft)

    var shownTools: [McpTool] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return tools.filter { tool in
            if let filter = permissionFilter, permission(for: tool.name) != filter { return false }
            guard !q.isEmpty else { return true }
            return tool.name.localizedCaseInsensitiveContains(q) || tool.description.localizedCaseInsensitiveContains(q)
        }
    }

    func permission(for tool: String) -> McpToolPermission {
        if let draft = draftPermissions[tool] { return draft }
        if draftOff.contains(tool) { return .blocked }
        return McpToolFilter.permission(entry, tool)
    }

    func count(for level: McpToolPermission) -> Int {
        tools.reduce(0) { $0 + (permission(for: $1.name) == level ? 1 : 0) }
    }

    var changedCount: Int {
        tools.reduce(0) { count, tool in
            let saved = savedPermissions[tool.name] ?? (savedOff.contains(tool.name) ? .blocked : .alwaysAllow)
            return count + (permission(for: tool.name) != saved ? 1 : 0)
        }
    }

    /// Keep the draft bar short. The disclosure summary reflects the full draft even when filtering.
    var draftSummary: String {
        let changes = changedCount
        return changes == 1 ? String(localized: "1 change") : String(localized: "\(changes) changes")
    }

    var permissionSummary: String {
        guard entry != nil, !redacted else {
            return tools.count == 1 ? "1 " + String(localized: "tool") : String(localized: "\(tools.count) tools")
        }
        if levels {
            return McpToolPermission.allCases.compactMap { level -> String? in
                let total = count(for: level)
                return total > 0 ? "\(level.title) \(total)" : nil
            }.joined(separator: " · ")
        }
        let enabled = tools.count - count(for: .blocked)
        return String(localized: "\(enabled) of \(tools.count) enabled")
    }

    /// What a tool comes back as when it is switched on again: the level it had before it was switched off in
    /// this draft, else the level stored under it. Never `.blocked`.
    private func restoredLevel(_ tool: String) -> McpToolPermission {
        let level = lastEnabledPermission[tool] ?? McpToolFilter.storedLevel(entry, tool)
        return level == .blocked ? .alwaysAllow : level
    }

    private func put(_ level: McpToolPermission, for tool: String) {
        let current = permission(for: tool)
        if level == .blocked {
            if current != .blocked { lastEnabledPermission[tool] = current }
            draftOff.insert(tool)
        } else {
            lastEnabledPermission[tool] = level
            draftOff.remove(tool)
        }
        draftPermissions[tool] = level
    }

    func setPermission(_ level: McpToolPermission, for tool: String) {
        guard !saving else { return }
        Haptics.play(.selection)
        put(level, for: tool)
        lockChanged?()
    }

    func setAllPermissions(_ level: McpToolPermission) {
        guard !saving else { return }
        Haptics.play(.selection)
        for tool in tools { put(level, for: tool.name) }
        lockChanged?()
    }

    func setTool(_ tool: String, on: Bool) {
        setPermission(on ? restoredLevel(tool) : .blocked, for: tool)
    }

    /// The All Tools switch. On brings back only the tools that are off, each at its own level: it never wipes the
    /// levels of the tools that were already on.
    func setAll(_ on: Bool) {
        guard !saving else { return }
        Haptics.play(.selection)
        for tool in tools {
            if !on { put(.blocked, for: tool.name) }
            else if permission(for: tool.name) == .blocked { put(restoredLevel(tool.name), for: tool.name) }
        }
        lockChanged?()
    }

    func discard() {
        draftOff = savedOff
        draftPermissions = savedPermissions
        lastEnabledPermission = [:]
        lockChanged?()
    }

    func save() {
        guard let store, dirty, !saving, canEditTools else { return }
        saving = true
        let discovered = tools.map(\.name)
        var policies: [String: McpToolPermission] = [:]
        for name in discovered { policies[name] = permission(for: name) }
        let disabled = discovered.filter { policies[$0] == .blocked }
        let before = entry
        lockChanged?()
        let start = ContinuousClock.now
        Task {
            var saved = false
            defer {
                saving = false
                lockChanged?()
                if leaveAfterSave { leaveAfterSave = false; if saved { onSaved?() } }
            }
            do {
                switch try await store.saveToolPolicies(name, permissions: policies, discovered: discovered, profile: profile) {
                case .saved, .unchanged:
                    Haptics.play(.success)
                    savedOff = draftOff
                    savedPermissions = draftPermissions
                    lastEnabledPermission = [:]
                    saved = true
                    await readEntry()
                    await parent.reloadServers()
                    AppLog.trace("connect", "connector \(name) tool policies saved in \(AppLog.ms(since: start)) ms, \(disabled.count) blocked of \(discovered.count)")
                case .gone:
                    AppLog.note("connect", "connector \(name) tool rules save: connector gone")
                    FailureAlert.present(title: String(localized: "Couldn’t Save"), reason: String(localized: "This connector is no longer on your gateway."), from: presenter)
                    await parent.reloadServers()
                    onGone?()
                case .rolledBack(let reason):
                    AppLog.note("connect", "connector \(name) tool rules save rolled back: \(McpEntryMask.phone.text(reason))")
                    FailureAlert.present(title: String(localized: "Couldn’t Save"), reason: String(localized: "Those tool rules were not saved. \(McpEntryMask.phone.text(reason))"), from: presenter)
                    await parent.reloadServers()
                case .lost(let reason):
                    lostEntry = before
                    AppLog.note("connect", "connector \(name) tool rules save lost the entry: \(McpEntryMask.phone.text(reason))")
                    FailureAlert.present(title: String(localized: "Couldn’t Save"),
                                         reason: String(localized: "\(name) was taken off \(bot) while saving and could not be put back. Add it again under Connectors."),
                                         detail: McpEntryMask.phone.text(reason), from: presenter)
                    await parent.reloadServers()
                }
            } catch let error as BotWriteError {
                if error.reason.contains("can be changed on the computer running Hermes") { redacted = true }
                AppLog.note("connect", "connector \(name) tool rules save failed after \(AppLog.ms(since: start)) ms: \(error.reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Save"), reason: error.reason, from: presenter)
            } catch {
                let reason = McpEntryMask.phone.text(CapabilitiesStore.detail(error))
                AppLog.note("connect", "connector \(name) tool rules save failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Save"), reason: String(localized: "Those tool rules were not saved. \(reason)"),
                                     from: presenter)
            }
        }
    }

    var canRemove: Bool {
        server != nil && store != nil && !isPlugin && !readOnly && !dirty && !saving && !removing
            && !signingIn && !checking && !parent.mcpToggling.contains(name)
    }

    func remove() {
        guard canRemove, let store else { return }
        removing = true
        invalidateProbe()
        let start = ContinuousClock.now
        Task {
            defer { removing = false }
            do {
                try await store.mcpRemove(name, profile: profile)
                await store.reloadMcp()
                guard self.store === store else { return }
                ServerIssues.shared.clear(profile: profile, name: name)
                // The directory also has an installed flag. Refresh it so this connector can be added again.
                Task { [parent, profile] in
                    guard parent.profile == profile, parent.store === store else { return }
                    await parent.reloadCatalog()
                }
                await parent.reloadServers()
                AppLog.trace("connect", "connector \(name) removed in \(AppLog.ms(since: start)) ms")
                Haptics.play(.success)
                if active { onGone?() }
            } catch {
                let reason = McpEntryMask.phone.text(CapabilitiesStore.detail(error))
                AppLog.note("connect", "connector \(name) remove failed after \(AppLog.ms(since: start)) ms: \(reason)")
                guard active else { return }
                FailureAlert.present(title: String(localized: "Couldn’t Remove \(name)"), reason: reason, from: presenter)
                if confirmedEnabled && toolsState == .idle { await readTools() }
            }
        }
    }
}

// MARK: - Page

final class ConnectorPageController: UIHostingController<InkBotScaledRoot<ConnectorPageView>> {
    let page: ConnectorPageModel

    init(model: CapabilitiesModel, server: McpServer, router: SettingsRouter,
         installed: McpCatalogEntry? = nil, suggestion: String? = nil) {
        page = ConnectorPageModel(parent: model, server: server, installed: installed, suggestion: suggestion)
        super.init(rootView: InkBotScaledRoot(ConnectorPageView(page: page, router: router)))
        title = DeviceWord.isMac ? (installed?.title ?? model.title(of: server)) : nil
        navigationItem.largeTitleDisplayMode = .never
        page.presenter = self
        page.onGone = { [weak self] in
            guard let self, let navigation = self.navigationController, let index = navigation.viewControllers.firstIndex(of: self), index > 0 else { return }
            navigation.popToViewController(navigation.viewControllers[index - 1], animated: true)
        }
        // [capabilities] 3x §17.5 f: leaving with unsaved tool changes asks first; while a Save is on its way, Back waits.
        navigationItem.backAction = UIAction { [weak self] _ in self?.leave() }
        page.onSaved = { [weak self] in self?.pop() }
        page.lockChanged = { [weak self] in self?.updateLock() }
    }

    private func pop() { inkBotBackOut() }

    /// Back: the question when there are unsaved changes (the words the plugin page uses), else straight back.
    func leave() {
        if page.saving { page.leaveAfterSave = true; return }
        // An offline refresh can make the page read-only while edits are still unsaved.
        guard page.dirty else { pop(); return }
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: String(localized: "Discard Changes?"), message: String(localized: "Your changes to \(page.name)’s tools haven’t been saved."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Discard Changes"), style: .destructive) { [weak self] _ in
            guard let self, !self.page.saving else { return }
            self.page.discard()
            self.pop()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Keep Editing"), style: .cancel))
        present(alert, animated: true)
    }

    /// Swipe-back is held while there are unsaved changes or a Save is on its way (the app's rule for editors,
    /// `EditingPage.updateModalLock`): the Back button is then the one way out, and it asks.
    private func updateLock() {
        guard let navigation = navigationController, navigation.topViewController === self else { return }
        let free = !page.dirty && !page.saving
        navigation.interactivePopGestureRecognizer?.isEnabled = free
        navigation.interactiveContentPopGestureRecognizer?.isEnabled = free
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateLock()
        page.didAppear()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        page.willDisappear()
        // The recognizers belong to the stack: the next page gets them back.
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        navigationController?.interactiveContentPopGestureRecognizer?.isEnabled = true
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        page.appear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController == nil || navigationController?.isBeingDismissed == true { page.disappear() }
    }
}

struct ConnectorPageView: View {
    @Bindable var page: ConnectorPageModel
    let router: SettingsRouter
    @State private var toolsExpanded = false
    @State private var tryAfterDismissal = false
    @State private var pendingExample: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var entry: McpCatalogEntry? {
        guard let server = page.server else { return nil }
        return page.parent.catalogEntry(for: server)
    }

    private var purpose: String {
        entry?.detailPurpose(agentName: page.bot) ?? McpCatalog.purpose(for: page.name) ?? page.server?.description ?? ""
    }

    private var examples: [String] {
        entry?.examples ?? McpCatalog.examples(for: page.name)
    }

    var body: some View {
        List { Group {
            if let server = page.server {
                if page.isSavedPreview {
                    CachedConnectorSections(title: page.parent.title(of: server), agent: page.bot, purpose: purpose, examples: examples) {
                        CatalogLogo(server: server, entry: entry, size: 66)
                    }
                    if let error = page.parent.serversError, page.parent.isConnected, !page.parent.serversLoading {
                        LoadErrorSection(title: String(localized: "Couldn’t Load Connectors"), reason: error) {
                            Task { await page.verifySavedPreview() }
                        }
                    }
                } else {
                    header(server)
                    suggestedRequests
                    connection(server)
                    if server.enabled, page.status != .needsAuth { tools }
                    about(server)
                    if !page.isPlugin, !page.readOnly { removeSection(server) }
                }
            } else {
                Section { Text("This connector is no longer on your gateway.").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        #if targetEnvironment(macCatalyst)
        .listSectionSpacing(dp(24))
        .contentMargins(.horizontal, DeviceWord.isMac ? nil : dp(20), for: .scrollContent)
        .contentMargins(.top, MacInset.top(otherwise: dp(10)), for: .scrollContent)
        #endif
        .accessibilityIdentifier("connector-page")
        .disabled(page.removing)
        .inkBotMacForm(settings: page.parent.settingsPage)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .onChange(of: page.parent.isConnected, initial: true) { _, online in
            if online && page.isSavedPreview { Task { await page.verifySavedPreview() } }
        }
        .onChange(of: page.isSavedPreview) { _, preview in
            if preview { page.disappear() } else { page.appear() }
        }
        .onChange(of: page.canTryInChat) { _, ready in
            if !ready { page.showConnected = false }
        }
        .sheet(isPresented: $page.showConnected, onDismiss: {
            guard tryAfterDismissal else { return }
            tryAfterDismissal = false
            tryInChat()
        }) {
            if let server = page.server { connectedConfirmation(server) }
        }
    }

    private func tryInChat(_ prompt: String? = nil) {
        guard page.canTryInChat else { return }
        router.tryConnectorInChat(profile: page.profile, prompt: prompt ?? page.suggestion ?? examples.first)
    }

    @ViewBuilder private var actions: some View {
        if page.dirty, page.canEditTools {
            HStack(spacing: dp(12)) {
                Text(page.draftSummary).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("mcp-tools-summary")
                Button("Discard") { page.discard() }.inkBotBorderedButtonStyle().disabled(page.saving)
                    .accessibilityIdentifier("mcp-tools-discard")
                Button(page.saving ? String(localized: "Saving…") : String(localized: "Save")) { page.save() }.inkBotProminentButtonStyle().disabled(page.saving)
                    .accessibilityIdentifier("mcp-tools-save")
            }
            .padding(.horizontal, dp(16)).padding(.vertical, dp(10))
            .inkBotGlassEffect(in: .rect(cornerRadius: dp(22)))
            .padding(.horizontal, dp(12)).padding(.bottom, dp(6))
        } else if let server = page.server, !page.readOnly, !page.removing, !page.dirty, !page.saving {
            if page.canAuthenticate, !page.needsOptionalSignIn {
                ConnectorActionBar(title: page.signingIn ? String(localized: "Signing in…") : String(localized: "Continue Sign-In"),
                                   working: page.signingIn, enabled: !page.checking,
                                   identifier: "connector-signin", action: { page.startSignIn() }) { agentCaption }
            } else if !server.enabled, !page.isPlugin {
                ConnectorActionBar(title: String(localized: "Enable for \(page.bot)"),
                                   working: page.desiredEnabled != nil, enabled: !page.parent.mcpToggling.contains(server.name),
                                   identifier: "connector-enable", action: { page.setEnabled(true) }) { agentCaption }
            } else if page.status == .ok {
                ConnectorActionBar(title: String(localized: "Try in Chat"), working: false, enabled: page.canTryInChat,
                                   identifier: "connector-try-chat", action: { tryInChat() }) { agentCaption }
            }
        }
    }

    private var agentCaption: some View {
        Text(verbatim: "\(String(localized: "Current Agent")) · \(page.bot)")
    }

    private func connectedConfirmation(_ server: McpServer) -> some View {
        let title = page.parent.title(of: server)
        return ScrollView {
            VStack(alignment: .leading, spacing: dp(16)) {
                HStack(alignment: .top) {
                    CatalogLogo(server: server, entry: entry, size: 56)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "checkmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.inkBotOnTintFill, Color.inkBotGreen)
                                .background(Color.inkBotGroupedCard, in: Circle())
                                .font(Font.inkBot(.title2))
                                .offset(x: dp(4), y: dp(4))
                                .accessibilityHidden(true)
                        }
                    Spacer()
                    Button { page.showConnected = false } label: {
                        Image(systemName: "xmark")
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel2)
                            .frame(width: dp(34), height: dp(34))
                            .background(Color.inkBotFill3, in: Circle())
                            .frame(width: dp(44), height: dp(44))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("connector-connected-close")
                }
                Text("Connected to \(title)")
                    .font(Font.inkBot(.title2, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .accessibilityAddTraits(.isHeader)
                Text("\(page.bot) can now use this connector.")
                    .font(Font.inkBot(.body)).foregroundStyle(Color.inkBotLabel2)
                Button("Try in Chat") {
                    tryAfterDismissal = true
                    page.showConnected = false
                }
                .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
                .disabled(!page.canTryInChat)
                .accessibilityIdentifier("connector-connected-try-chat")
            }
            .padding(dp(24))
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(dp(280)), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.inkBotGroupedPage)
    }

    @ViewBuilder private func header(_ server: McpServer) -> some View {
        let category = entry?.categoryTitle ?? McpCatalog.categoryTitle(for: page.name) ?? (page.isPlugin ? String(localized: "Plugin") : "")
        Section {
            ConnectorAppHero(title: page.parent.title(of: server), category: category, status: words(page.status), purpose: purpose) {
                CatalogLogo(server: server, entry: entry, size: 66)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private var suggestedRequests: some View {
        if !examples.isEmpty, !page.readOnly, page.status == .ok || (page.status == .off && !page.isPlugin) || page.canAuthenticate {
            Section {
                ConnectorExamples(examples: examples, identifier: "connector-example") { example in
                    if page.canTryInChat { tryInChat(example) }
                    else if page.status == .off || page.canAuthenticate { pendingExample = example }
                }
                .disabled(page.dirty || page.saving || page.signingIn || page.checking || page.desiredEnabled != nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .confirmationDialog(page.status == .off ? String(localized: "Currently Disabled") : String(localized: "Needs sign-in"),
                                    isPresented: Binding(get: { pendingExample != nil }, set: { if !$0 { pendingExample = nil } }),
                                    titleVisibility: .visible, presenting: pendingExample) { example in
                    if page.status == .off {
                        Button("Enable for \(page.bot)") { page.suggestion = example; page.setEnabled(true) }
                    } else if page.canAuthenticate {
                        Button("Continue Sign-In") { page.suggestion = example; page.startSignIn() }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { example in Text(example) }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Font.inkBot(.title3, weight: .semibold))
            .foregroundStyle(Color.inkBotLabel)
            .textCase(nil)
            .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
    }

    @ViewBuilder private func connection(_ server: McpServer) -> some View {
        let state = page.status
        let writable = !page.readOnly && !page.isPlugin
        Section {
            if writable {
                Toggle(isOn: Binding(get: { page.desiredEnabled ?? server.enabled }, set: { page.setEnabled($0) })) {
                    Label("Enable for \(page.bot)", systemImage: "person.crop.circle")
                        .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel)
                }
                .disabled(page.dirty || page.saving || (page.desiredEnabled == nil && page.parent.mcpToggling.contains(server.name)))
                .tint(Color(uiColor: InkBotPalette.toggleOn))
                .accessibilityIdentifier("connector-page-switch")
            } else {
                LabeledContent(page.bot, value: server.enabled ? String(localized: "Enabled") : String(localized: "Off"))
                    .foregroundStyle(Color.inkBotLabel, Color.inkBotLabel2)
            }
            if let reason = page.reason, state != .off || writable {
                Text(reason)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(tone(state).words)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, dp(4))
                    .accessibilityIdentifier("connector-page-reason")
            }
            if page.needsOptionalSignIn, page.canAuthenticate {
                Button(page.signingIn ? String(localized: "Signing in…") : String(localized: "Sign In to Shop Account")) {
                    page.startSignIn()
                }
                .disabled(page.signingIn || page.saving || page.checking || page.dirty)
                .accessibilityIdentifier("connector-signin")
            }
            if server.enabled, state != .needsAuth {
                let retry = state == .error || page.toolsState == .failed
                let title = retry ? String(localized: "Try Again") : (state == .unknown ? String(localized: "Check Now") : String(localized: "Refresh Tools"))
                Button { page.check() } label: {
                    Label(page.checking ? String(localized: "Checking…") : title, systemImage: "arrow.clockwise")
                        .font(Font.inkBot(.subheadline))
                }
                .disabled(!page.confirmedEnabled || page.checking || page.toolsState == .reading || page.signingIn || page.dirty || page.saving)
                .accessibilityIdentifier("connector-retry")
            }
        } header: { sectionTitle(String(localized: "Access Scope")) }
    }

    private func about(_ server: McpServer) -> some View {
        Section {
            Button {
                router.push(ConnectorAdvancedController(page: page, router: router))
            } label: {
                HStack(spacing: dp(12)) {
                    Image(systemName: "info.circle").foregroundStyle(Color.inkBotLabel2).accessibilityHidden(true)
                    InkBotResponsiveRow(spacing: dp(4), verticalSpacing: dp(4)) {
                        Text("Advanced").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel)
                    } trailing: {
                        Text("The configuration and logs").font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                    }
                    SettingsChevron()
                }
                .frame(minHeight: dp(38))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("connector-advanced")
            if page.isPlugin {
                Button("Open Plugins") {
                    router.push(CapabilitiesViewController(services: page.parent.services, profile: page.profile, tab: .plugins))
                }
                .accessibilityIdentifier("connector-open-plugins")
            }
        } header: { sectionTitle(String(localized: "About This Connection")) } footer: { InkBotSectionFooter {
            if page.isPlugin, let plugin = server.plugin { Text("Provided by the \(plugin) plugin.") }
            else if let host = server.url.flatMap({ URL(string: $0)?.host }) { Text(host) }
        } }
    }

    private func removeSection(_ server: McpServer) -> some View {
        let shown = page.parent.title(of: server)
        return Section {
            Button("Remove \(shown)", role: .destructive) {
                TextPrompt.confirm(title: String(localized: "Remove \(shown)?"),
                                   message: String(localized: "\(page.bot) stops using it. Nothing else is deleted from \(HostWord.phrase)."),
                                   action: String(localized: "Remove"), style: .actionSheet, from: router.presenter) {
                    page.remove()
                }
            }
            .inkBotMacFormButton(destructive: true)
            .disabled(!page.canRemove)
            .accessibilityIdentifier("connector-remove")
        }
    }

    private func tone(_ state: ConnectorPageModel.Status) -> ConnectorTone {
        switch state {
        case .ok: .good
        case .probing, .unknown: .busy
        case .off: .quiet
        case .needsAuth: .warn
        case .error: .bad
        }
    }

    private func words(_ state: ConnectorPageModel.Status) -> String {
        switch state {
        case .ok: String(localized: "Connected")
        case .probing: String(localized: "Connecting…")
        case .off: String(localized: "Off")
        case .needsAuth: String(localized: "Needs sign-in")
        case .error: String(localized: "Couldn’t connect")
        case .unknown: String(localized: "Starts when needed")
        }
    }

    private var tools: some View {
        Section {
            switch page.toolsState {
            case .idle, .reading:
                InkBotDelayedProgressView(label: String(localized: "Reading the tool list"), labelFont: Font.inkBot(.body))
            case .failed:
                Text("Tool list unavailable.").foregroundStyle(Color.inkBotLabel2)
            case .loaded:
                if page.tools.isEmpty {
                    Text("This connector brings no tools.").foregroundStyle(Color.inkBotLabel2)
                } else {
                    Button {
                        toolsExpanded.toggle()
                    } label: {
                        HStack(spacing: dp(12)) {
                            VStack(alignment: .leading, spacing: dp(4)) {
                                Text("Tool Permissions").foregroundStyle(Color.inkBotLabel)
                                Text(page.permissionSummary).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: toolsExpanded ? "chevron.up" : "chevron.down")
                                .font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3)
                                .accessibilityHidden(true)
                        }
                        .padding(.vertical, dp(4))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mcp-tools-disclosure")
                    .accessibilityValue(toolsExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
                    if toolsExpanded { toolRows }
                }
            }
        } footer: { InkBotSectionFooter {
            if page.redacted { Text("This connector’s tool list can be changed on \(HostWord.phrase).") }
            else if toolsExpanded, page.levels, page.canEditTools, page.toolsState == .loaded, !page.tools.isEmpty {
                if page.levelsCanAsk {
                    Text("Auto-review asks before a call that changes something. Needs approval asks every time. \(page.bot) waits for your answer.")
                } else {
                    Text("Hermes on \(HostWord.phrase) is too old to ask you. Until it is updated, a tool set to Auto-review or Needs approval is refused when it would have asked.")
                }
            }
        } }
    }

    @ViewBuilder private var toolRows: some View {
        let editable = page.canEditTools
        let levels = page.levels
        if page.tools.count > 8 {
            TextField("Search \(page.tools.count) tools", text: $page.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("mcp-tools-search")
        }
        if levels, page.tools.count > 3 || page.tools.contains(where: { page.permission(for: $0.name) != .alwaysAllow }) {
            let filterChips = Group {
                filterChip(title: String(localized: "All (\(page.tools.count))"), active: page.permissionFilter == nil, id: "mcp-filter-all") {
                    page.permissionFilter = nil
                }
                ForEach(McpToolPermission.allCases, id: \.self) { level in
                    let c = page.count(for: level)
                    filterChip(title: "\(level.shortTitle) (\(c))", active: page.permissionFilter == level, id: "mcp-filter-\(level.rawValue)") {
                        page.permissionFilter = page.permissionFilter == level ? nil : level
                    }
                }
            }
            #if targetEnvironment(macCatalyst)
            PagesFlowLayout(spacing: dp(8), lineSpacing: 8) {
                filterChips
            }
            .padding(.vertical, dp(2))
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowInsets(EdgeInsets(top: dp(6), leading: dp(16), bottom: dp(6), trailing: dp(16)))
            #else
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: dp(8)) {
                    filterChips
                }
                .padding(.vertical, dp(2))
            }
            .listRowInsets(EdgeInsets(top: dp(6), leading: dp(16), bottom: dp(6), trailing: dp(16)))
            #endif
        }
        if editable, page.search.isEmpty, page.permissionFilter == nil, !page.tools.isEmpty {
            if levels {
                HStack(spacing: dp(12)) {
                    Text("All Tools").font(Font.inkBot(.body, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(McpToolPermission.allCases, id: \.self) { level in
                            Button {
                                page.setAllPermissions(level)
                            } label: {
                                Label(level.title, systemImage: level.symbol)
                            }
                        }
                    } label: {
                        HStack(spacing: dp(4)) {
                            Text("Set All")
                            Image(systemName: "chevron.up.chevron.down").font(Font.inkBot(.caption2))
                        }
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .foregroundStyle(Color.inkBotTint)
                        .padding(.horizontal, dp(10)).padding(.vertical, dp(6))
                        .background(Color.inkBotTint.opacity(0.12), in: .capsule)
                    }
                    .disabled(page.saving)
                    .accessibilityLabel(String(localized: "Set permission for all tools"))
                    .accessibilityIdentifier("mcp-tools-policy-all")
                    Toggle("", isOn: Binding(get: { page.draftOff.isEmpty }, set: { page.setAll($0) }))
                        .labelsHidden()
                        .inkBotMacRowSwitch()
                        .disabled(page.saving)
                        .accessibilityLabel(String(localized: "All Tools"))
                        .accessibilityHint("Turn every tool on or off")
                        .accessibilityIdentifier("mcp-tool-switch-all")
                }
            } else {
                Toggle(isOn: Binding(get: { page.draftOff.isEmpty }, set: { page.setAll($0) })) {
                    Text("All Tools").font(Font.inkBot(.body, weight: .semibold))
                }
                .disabled(page.saving)
                .accessibilityHint("Turn every tool on or off")
                .accessibilityIdentifier("mcp-tool-switch-all")
            }
        }
        if page.shownTools.isEmpty {
            Text("No tool matches these filters.").foregroundStyle(Color.inkBotLabel2)
        }
        ForEach(page.shownTools) { tool in
            let current = page.permission(for: tool.name)
            HStack(spacing: dp(12)) {
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(tool.name).font(Font.inkBotMono(.body)).foregroundStyle(current == .blocked ? Color.inkBotLabel2 : Color.inkBotLabel)
                    if !tool.description.isEmpty {
                        Text(tool.description).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(2)
                    }
                    if levels, editable {
                        Menu {
                            ForEach(McpToolPermission.allCases, id: \.self) { level in
                                Button {
                                    page.setPermission(level, for: tool.name)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Label(level.title, systemImage: level == current ? "checkmark" : level.symbol)
                                        Text(level.subtitle)
                                    }
                                }
                            }
                        } label: {
                            permissionBadge(current, interactive: true)
                        }
                        .disabled(page.saving)
                        .accessibilityLabel("\(tool.name), \(current.title)")
                        .accessibilityHint(current.subtitle)
                        .accessibilityIdentifier("mcp-tool-permission-\(tool.name)")
                    } else if levels {
                        permissionBadge(current, interactive: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if editable {
                    Toggle("", isOn: Binding(get: { current != .blocked }, set: { page.setTool(tool.name, on: $0) }))
                        .labelsHidden()
                        .inkBotMacRowSwitch()   // [mac] Stress test 2026-10-28 round 6
                        .disabled(page.saving)
                        .accessibilityLabel(tool.name)
                        .accessibilityIdentifier("mcp-tool-switch-\(tool.name)")
                } else if !levels, current == .blocked {
                    Text("Off").font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                }
            }
            .padding(.vertical, levels ? dp(4) : dp(4))
        }
    }

    private func filterChip(title: String, active: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            Text(title)
                .font(Font.inkBot(.caption, weight: .semibold))
                .foregroundStyle(active ? Color.inkBotOnTintFill : Color.inkBotLabel2)
                .padding(.horizontal, dp(10)).padding(.vertical, dp(6))
                .background(active ? Color.inkBotTintFill : Color.inkBotFill3, in: .capsule)
                .inkBotPointerFill(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func permissionBadge(_ level: McpToolPermission, interactive: Bool) -> some View {
        let tint: Color = switch level {
        case .alwaysAllow: Color.inkBotLabel2
        case .autoReview: Color.inkBotTint
        case .needsApproval: Color.inkBotOrange
        case .blocked: Color.inkBotRed
        }
        return HStack(spacing: dp(4)) {
            Image(systemName: level.symbol).font(Font.inkBot(.caption2))
            Text(level.title).font(Font.inkBot(.caption, weight: .semibold))
            if interactive {
                Image(systemName: "chevron.up.chevron.down").font(Font.inkBot(.caption2))
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, dp(8)).padding(.vertical, dp(4))
        .background(tint.opacity(0.12), in: .capsule)
    }
}
