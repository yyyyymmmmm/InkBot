// Capabilities for one bot (spec 1x-settings §9): its skills (switches, the official catalog's installs) and its
// connectors (MCP servers with live status and a switch). Each list keeps its last answer painted while it refreshes;
// writes are optimistic and flip back on failure.

import Observation
import UIKit

enum CapabilitiesTab: String, CaseIterable, Identifiable {
    case skills, tools, connectors, plugins   // [capabilities] four tabs (3x §2)
    var id: String { rawValue }
    var title: String {
        switch self {
        case .skills: String(localized: "Skills")
        case .tools: String(localized: "Tools")
        case .connectors: String(localized: "Connectors")
        case .plugins: String(localized: "Plugins")
        }
    }
    var prompt: String {
        switch self {
        case .skills: String(localized: "Search Skills")
        case .tools: String(localized: "Search Tools")
        case .connectors: String(localized: "Search Connectors")
        case .plugins: String(localized: "Search Plugins")
        }
    }
}

@MainActor @Observable
final class CapabilitiesModel {
    /// A directory opened from an individual member keeps the same installation
    /// target in the market, previews and connector details.
    let botLocked: Bool
    private var selectedProfile: String
    var profile: String {
        get { selectedProfile }
        set {
            guard !botLocked, newValue != selectedProfile else { return }
            selectedProfile = newValue
            profileChanged()
        }
    }
    /// [connectors] The managed half of the Connectors tab: apps reached through the bot's Nous account.
    let managed: ManagedAppsModel?
    /// [cap-pages] The one list this page shows (each list is its own page now, so it never changes).
    let tab: CapabilitiesTab
    /// [macpass-settings2] Opened under Settings: on the Mac the pages it opens (a connector's, a tool's, an app's) take
    /// Settings' readable column and rows, as the list does. They ran the pane's whole width, 60 pt left of the list.
    var settingsPage = false
    /// The search field filters the list of the tab showing (skills: name, description, category; connectors: name,
    /// plugin, transport). Its prompt follows the tab.
    var query = ""

    // Skills
    /// A confirmation or retry belongs to the gateway and bot that presented it.
    struct MarketScope: Equatable {
        let profile: String
        let account: String?
        let service: ObjectIdentifier?
    }

    var marketScope: MarketScope {
        MarketScope(profile: profile, account: services.account?.id, service: service.map { ObjectIdentifier($0) })
    }
    private let marketAccount: String?
    var isMarketAccount: Bool { services.account?.id == marketAccount }

    /// Progress stays with the agent even when the picker changes during a write.
    struct MarketWork {
        var toggling: Set<String> = []
        var locking: Set<String> = []
        var running: Set<String> = []
        var checking = false
        var updating = false
        var disabling: (done: Int, total: Int)?
        var pluginBusy: Set<String> = []
        var toolToggling: Set<String> = []
    }
    var work: [String: MarketWork] = [:]
    private var installedSkillsChoice: Bool?
    /// Unknown is distinct from empty. A manual choice wins over a late response.
    var showInstalledSkills: Bool {
        get { installedSkillsChoice ?? (skills?.isEmpty != true) }
        set { installedSkillsChoice = newValue }
    }
    var skills: [SkillInfo]?
    var official: [OfficialSkill]?
    var skillsError: String?
    var skillsLoading = false
    var officialError: String?
    @ObservationIgnored private var skillsRevision = 0
    var toggling: Set<String> { work[profile]?.toggling ?? [] }
    var locking: Set<String> { work[profile]?.locking ?? [] }
    /// Hub skills with an upstream update (`GET /api/skills/hub/updates`, Hermes 0.23.2+).
    var skillUpdates: [SkillHubUpdate] = []
    var checkingSkillUpdates: Bool { work[profile]?.checking ?? false }
    var updatingSkills: Bool { work[profile]?.updating ?? false }
    /// Official identifiers (or skill names, for an uninstall) whose action is running.
    var running: Set<String> { work[profile]?.running ?? [] }
    /// [hub] The Skills Hub search (the desktop's `HubSkillsSection`): the query it answered, its results, the hub
    /// identifiers already installed. `hubUnsupported`: this gateway has no hub search (an older Hermes), so no row.
    var hubQuery: String?
    var hubResults: [HubSkill]?
    var hubInstalled: Set<String> = []
    var hubSearching = false
    var hubError: String?
    var hubUnsupported = false

    // Connectors
    private var connectedChoice: Bool?
    /// A manual choice wins over late responses from either source.
    var showConnectedConnectors: Bool {
        get { connectedChoice ?? !connectorsKnownEmpty }
        set { connectedChoice = newValue }
    }
    var connectorsKnownEmpty: Bool {
        guard servers?.isEmpty == true, serversError == nil else { return false }
        guard let managed else { return true }
        switch managed.phase {
        case .loading, .failed: return false
        case .ready: return managed.refreshError == nil && !managed.apps.contains(where: \.isMine)
        default: return true
        }
    }
    var servers: [McpServer]?
    var serversError: String?
    var serversLoading = false
    private(set) var serversFromCache = false
    @ObservationIgnored private var serverRevision = 0
    var mcpToggling: Set<String> = []
    /// [directory] Hermes' own app catalog (`GET /api/mcp/catalog`): nil until read, and when the gateway has none.
    var catalog: [McpCatalogEntry]?
    var catalogUnsupported = false
    var catalogLoading = false
    var catalogError: String?
    @ObservationIgnored var catalogRevision = 0
    @ObservationIgnored var catalogCache: [String: [McpCatalogEntry]] = [:]

    // [capabilities] 3x: notices, tools, plugins (methods live in CapabilitiesModel+*.swift)
    var installNotices: [InstallNotice] = []
    var skillsNotice: String?
    var refreshFailed: CapabilitiesTab?
    var disabling: (done: Int, total: Int)? { work[profile]?.disabling }
    var toolsets: [Toolset]?
    var toolFilter: ToolFilter = .all
    @ObservationIgnored var toolsRevision = 0
    var toolsError: String?
    var toolsTooOld = false
    var toolUsage: [String: Int]?
    var toolToggling: Set<String> { work[profile]?.toolToggling ?? [] }
    var toolSort: ToolSort = ToolSort.saved { didSet { UserDefaults.standard.set(toolSort.rawValue, forKey: "capabilities.tools.sort") } }
    var serversNotice: String?
    private var installedPluginsChoice: Bool?
    /// A known empty list opens discovery. Never switch away from the user's explicit choice.
    var showInstalledPlugins: Bool {
        get { installedPluginsChoice ?? !(plugins?.isEmpty ?? pluginPreview?.isEmpty ?? false) }
        set { installedPluginsChoice = newValue }
    }
    var plugins: [PluginInfo]?
    /// A disk snapshot has no settings or switch keys. Keep it separate from actionable plugin rows.
    var pluginPreview: [PluginListCache.Plugin]?
    var pluginsError: String?
    var pluginsUnavailable = false
    var pluginBusy: Set<String> { work[profile]?.pluginBusy ?? [] }
    @ObservationIgnored var pluginRevision = 0
    @ObservationIgnored var pagesRevision = 0
    var pluginsLoading = false
    var pluginNotice: String?
    var pluginNeedsKeys = false
    var pluginWarnings: [String: [String]] = [:]
    var pluginNoticeAction: PluginNoticeAction?
    var kanbanTick = 0
    /// [plugin-pages] The pages this bot's plugins add (`GET /api/dashboard/plugins`): nil until read, and on a
    /// gateway that doesn't list them.
    var dashboardPages: [PluginDashboardPage]?
    /// [plugin-pages] Plugins a rescan was already asked for, by bot (one rescan per plugin while the app runs).
    @ObservationIgnored var pagesRescanned: [String: Set<String>] = [:]
    /// The connector row to scroll to when the page was opened from an issue (§8.5).
    var focusServer: String?
    /// The connector VoiceOver should land on after that scroll (§17.5 e).
    var spokenServer: String?
    @ObservationIgnored var toolCache: [String: [Toolset]] = [:]
    @ObservationIgnored var usageCache: [String: (at: Date, counts: [String: Int])] = [:]
    @ObservationIgnored var pluginCache: [String: [PluginInfo]] = [:]
    @ObservationIgnored var loadedAt: [String: Date] = [:]

    @ObservationIgnored let services: any AppServices
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored private var skillCache: [String: (skills: [SkillInfo], official: [OfficialSkill]?)] = [:]
    @ObservationIgnored private var serverCache: [String: [McpServer]] = [:]
    @ObservationIgnored private var statusTimer: Task<Void, Never>?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var waitTimer: Timer?
    @ObservationIgnored private nonisolated(unsafe) var updateObserver: NSObjectProtocol?
    private static let liveModels = NSHashTable<CapabilitiesModel>.weakObjects()

    init(services: any AppServices, profile: String?, tab: CapabilitiesTab, botLocked: Bool = false) {
        self.services = services
        self.botLocked = botLocked
        marketAccount = services.account?.id
        selectedProfile = profile ?? "default"
        self.tab = tab
        let store = (services as? SettingsServices)?.capabilities as? CapabilitiesStore
        managed = store.map { ManagedAppsModel(client: $0.client, profile: profile ?? "default",
                                               summaries: tab == .connectors ? $0.connectorLists : nil) }
        managed?.readOnly = store?.readOnlyGateway ?? false
        managed?.connectorsShowing = tab == .connectors
        seedConnectors()
        seedFromWarmUp()                               // [offline] §6.10: rows in the first frame
        if tab == .tools { seedTools() }
        if tab == .plugins { seedPluginList() }
        // [plugin-updates] An update that ran in the sheet (from Settings, or a plugin's page): the list reads again.
        updateObserver = NotificationCenter.default.addObserver(forName: PluginUpdateFlow.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.plugins != nil || self.tab == .plugins else { return }
                Task { await self.reloadPlugins() }
            }
        }
        Self.liveModels.add(self)
    }

    isolated deinit {
        statusTimer?.cancel()
        waitTimer?.invalidate()
        if let updateObserver { NotificationCenter.default.removeObserver(updateObserver) }
    }

    /// Releases cached payloads for profiles other than the currently selected one.
    func trimInactiveProfiles() {
        let active = profile
        skillCache = skillCache.filter { $0.key == active }
        serverCache = serverCache.filter { $0.key == active }
        catalogCache = catalogCache.filter { $0.key == active }
        toolCache = toolCache.filter { $0.key == active }
        usageCache = usageCache.filter { $0.key == active }
        pluginCache = pluginCache.filter { $0.key == active }
        pagesRescanned = pagesRescanned.filter { $0.key == active }
        loadedAt = loadedAt.filter { $0.key.hasSuffix("|\(active)") }
    }

    /// Trims non-active profile caches on any open Capabilities page, and drops the global Marketplace catalogs from
    /// memory whenever Capabilities/Marketplace is not open.
    static func trimCaches() {
        let models = liveModels.allObjects
        for model in models {
            model.trimInactiveProfiles()
            model.store?.recentPluginLists.removeAll()
        }
        if models.isEmpty {
            PluginCatalogStore.shared.trimMemory()
            SkillCatalogStore.shared.trimMemory()
        }
    }

    /// `nonisolated` so the closure registered on `MemoryTrim.queue` carries no implicit `@MainActor` check.
    nonisolated static func installMemoryTrim() {
        MemoryTrim.register("capabilities") { _ in
            PagesCache.flush()
            Task { @MainActor in
                CapabilitiesWarmCache.shared.trimMemory()
                PluginListCache.shared.trimMemory()
                CapabilitiesModel.trimCaches()
            }
            return 0
        }
    }

    /// [offline] §6.10: what the launch warm-up (or this page: [load-cache] up to a week ago, kept on disk) read for this
    /// bot fills the first frame; `load()` refreshes behind it as before.
    private func seedFromWarmUp() {
        guard isMarketAccount, skillCache[profile] == nil, let account = (services as? AppModel)?.account?.id,
              let warm = CapabilitiesWarmCache.shared.seed(account: account, profile: profile) else { return }
        skillCache[profile] = (warm.skills, warm.official)
        skills = warm.skills
        official = warm.official
    }

    var service: (any CapabilitiesService)? { (services as? SettingsServices)?.capabilities }
    /// The concrete store: the 3x calls (tools, connectors, plugins) are not on the protocol.
    var store: CapabilitiesStore? { service as? CapabilitiesStore }
    var readOnly: Bool { store?.readOnlyGateway ?? false }
    var isConnected: Bool { services.connection == .ready }

    /// The visible bots for the picker ("Hermes" = `default` first).
    var bots: [Bot] {
        let visible = services.bots.filter { !$0.hidden && (!botLocked || $0.id == profile) }
        return visible.sorted { a, b in a.id == "default" ? true : b.id == "default" ? false : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
    }

    var botName: String { services.bots.first { $0.id == profile }?.name ?? (profile == "default" ? "Hermes" : RosterRules.titleCase(profile)) }
    var botHead: JSONValue? { services.bots.first { $0.id == profile }?.head }

    /// The Bot picker's list: `bots`, plus a stand-in for this page's bot when it isn't among them (roster not loaded
    /// yet, or a hidden bot), so the row still says which bot the page covers (UX study #49).
    var pickerBots: [Bot] {
        let visible = bots
        guard !visible.contains(where: { $0.id == profile }) else { return visible }
        let current = Bot(id: profile, name: botName, role: nil, preview: nil, lastActive: nil, isWorking: false,
                          unread: false, pinned: false, pinOrder: nil, sectionName: nil, hidden: false,
                          canonicalSessionId: nil, head: botHead)
        return [current] + visible
    }

    // MARK: Lifecycle

    func appear() {
        load()
        startStatusTimer()
        startSkillEvents()
    }

    func disappear() {
        statusTimer?.cancel(); statusTimer = nil
        eventsTask?.cancel(); eventsTask = nil
        waitTimer?.invalidate(); waitTimer = nil
    }

    private func startSkillEvents() {
        guard eventsTask == nil, let client = store?.client else { return }
        let stream: AsyncStream<GatewayEvent> = client.events(matching: ["skills.changed"])
        eventsTask = Task { [weak self] in
            for await event in stream {
                guard let self else { return }
                if event.type == "skills.changed", self.tab == .skills || self.skills != nil {
                    await self.reloadSkills()
                }
            }
        }
    }

    private func profileChanged() {
        installedSkillsChoice = nil
        installedPluginsChoice = nil
        skillsRevision += 1
        skillsLoading = false
        officialError = nil
        hubSearching = false
        seedFromWarmUp()                               // [offline] §6.10
        skills = skillCache[profile]?.skills
        official = skillCache[profile]?.official
        connectedChoice = nil
        serverRevision += 1
        catalogRevision += 1
        serversLoading = false
        catalogLoading = false
        catalogError = nil
        seedConnectors()
        catalog = catalogCache[profile]   // [directory]
        catalogUnsupported = catalog?.isEmpty == true
        skillsError = nil
        serversError = nil
        skillUpdates = []
        pluginRevision += 1
        pagesRevision += 1
        pluginsLoading = false
        toolFilter = .all
        toolsRevision += 1
        toolsTooOld = false
        toolsets = toolCache[profile]; toolsError = nil; toolUsage = usageCache[profile]?.counts
        if tab == .tools { seedTools() }
        plugins = pluginCache[profile]; pluginsError = nil
        pluginPreview = nil; pluginsUnavailable = false
        pluginWarnings = [:]; pluginNeedsKeys = false; pluginNoticeAction = nil
        dashboardPages = nil
        if plugins != nil, fresh("plugins") { Task { await reloadPages() } }
        skillsNotice = nil; serversNotice = nil; pluginNotice = nil; refreshFailed = nil
        hubQuery = nil; hubResults = nil; hubError = nil; hubInstalled = []   // [hub] results belong to one bot
        hubUnsupported = false   // [hub] one bot's older Hermes doesn't speak for another bot's gateway
        managed?.profile = profile   // [connectors] reads that bot's managed apps (when the tab shows)
        load()
    }

    func load() {
        switch tab {
        case .skills:
            // The public directory is independent of both gateway reads and of the selected segment.
            if presenter != nil { Task { await SkillCatalogStore.shared.load() } }
            if !skillsLoading, !fresh("skills") { Task { await reloadSkills() } }
        case .tools: if fresh("tools") { return }; Task { await reloadTools() }
        case .connectors:   // [connectors] [directory]
            // [perf] Like the other tabs: a pop back from a connector page does not read everything again (§2).
            if !serversLoading, !fresh("servers") { Task { await reloadServers() } }
            if !catalogLoading, !fresh("catalog") { Task { await reloadCatalog() } }
            managed?.load()
        case .plugins:
            seedPluginList()
            if presenter != nil { Task { await PluginCatalogStore.shared.load() } }
            if !pluginsLoading, !fresh("plugins") { Task { await reloadPlugins() } }
        }
    }

    /// A tab whose list was read under 30 s ago is not read again by a tab switch (§2).
    func fresh(_ kind: String) -> Bool {
        guard let at = loadedAt["\(kind)|\(profile)"] else { return false }
        return Date().timeIntervalSince(at) < 30
    }
    func stamp(_ kind: String, _ profile: String) { loadedAt["\(kind)|\(profile)"] = Date() }

    /// "Refresh" in the menu and pull-to-refresh: the showing tab, past every cache.
    func refresh() async {
        refreshFailed = nil
        switch tab {
        case .skills:
            if presenter != nil { Task { await SkillCatalogStore.shared.load(force: true) } }
            await reloadSkills()
        case .tools: usageCache[profile] = nil; await reloadTools()
        case .connectors:
            // [perf] The three reads together: the refresh waits for the slowest, not their sum.
            async let s: Void = reloadServers()
            async let c: Void = reloadCatalog()      // [directory]
            async let m: Void = managed?.reload() ?? ()   // [connectors]
            _ = await (s, c, m)
        case .plugins:
            if presenter != nil { Task { await PluginCatalogStore.shared.load(force: true) } }
            await reloadPlugins()
        }
    }

    /// Retried when the gateway link returns.
    func waitForLink() {
        guard waitTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AppVisibility.shared.isVisible, self.isConnected else { return }
                self.waitTimer?.invalidate(); self.waitTimer = nil
                self.load()
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        waitTimer = timer
    }

    // MARK: Skills

    var canEditSkills: Bool { isMarketAccount && skills != nil && !readOnly && isConnected && service != nil }

    func invalidateSkills(for profile: String) {
        loadedAt["skills|\(profile)"] = nil
        skillCache[profile] = nil
    }

    /// The catalog can finish first, even if the installed list fails. It never owns the list's error state.
    private func readOfficialSkills(scope: MarketScope, revision: Int) async {
        guard let service, scope == marketScope, revision == skillsRevision else { return }
        let profile = scope.profile
        do {
            let rows = try await service.officialSkills(profile)
            guard revision == skillsRevision, scope == marketScope, !Task.isCancelled else { return }
            official = rows
            officialError = nil
            skillCache[profile]?.official = rows
        } catch {
            guard revision == skillsRevision, scope == marketScope, !Task.isCancelled else { return }
            if let http = error as? HTTPError, [404, 405].contains(http.status) { return }
            if official == nil { officialError = CapabilitiesStore.detail(error) }
        }
    }

    func reloadSkills() async {
        guard let service, isMarketAccount else { return }
        guard isConnected else {
            if skills == nil { skillsError = nil }
            waitForLink()
            return
        }
        let profile = self.profile
        let scope = marketScope
        skillsRevision += 1
        let revision = skillsRevision
        skillsLoading = true
        officialError = nil
        defer { if revision == skillsRevision { skillsLoading = false } }
        async let catalogRead: Void = readOfficialSkills(scope: scope, revision: revision)
        let start = ContinuousClock.now
        do {
            // [offline] §6.2: one quick retry, none after a timeout or while the gateway cannot be reached.
            let installed = try await QueryRetry.read { try await service.skills(profile) }
            guard revision == skillsRevision, scope == marketScope, !Task.isCancelled else { return }
            skills = installed
            skillCache[profile] = (installed, official)
            skillsError = nil
            if refreshFailed == .skills { refreshFailed = nil }
            stamp("skills", profile)
            await catalogRead
            guard revision == skillsRevision, scope == marketScope, !Task.isCancelled else { return }
            // [load-cache] The next launch's first frame (and its warm-up, which skips a bot read under 30 min ago).
            if let account = scope.account, services is AppModel {
                CapabilitiesWarmCache.shared.store(skills: installed, official: official, account: account, profile: profile)
            }
            AppLog.trace("plugins", "skills load \(AppLog.tag(profile)) in \(AppLog.ms(since: start)) ms: \(installed.count) installed, \(official?.count ?? 0) official")
        } catch {
            guard revision == skillsRevision, scope == marketScope, !Task.isCancelled else { return }
            loadedAt["skills|\(profile)"] = nil
            if skills == nil { skillsError = CapabilitiesStore.detail(error) }
            else if tab == .skills { refreshFailed = .skills }
            AppLog.note("plugins", "skills load \(AppLog.tag(profile)) failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
            if !isConnected { waitForLink() }
            await catalogRead
        }
    }

    /// Installed, by usage then name, matching the search.
    var shownSkills: [SkillInfo] {
        (skills ?? []).filter(matches).sorted { a, b in (a.usage ?? 0) != (b.usage ?? 0) ? (a.usage ?? 0) > (b.usage ?? 0) : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
    }

    /// The row to scroll to once the Connectors list is there: the connector the issue named, else the first one
    /// with an issue. Nil until then, and nil again once used.
    var focusTarget: String? {
        guard let wanted = focusServer, tab == .connectors, let servers, !servers.isEmpty else { return nil }
        if servers.contains(where: { $0.name == wanted }) { return wanted }
        return servers.first { ServerIssues.kind(of: $0) != nil }?.name
    }

    /// Connectors matching the search, in the gateway's order.
    var shownServers: [McpServer] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return servers ?? [] }
        return (servers ?? []).filter {
            matches(name: $0.name, description: $0.plugin ?? "", category: $0.transport)
                || matches(name: title(of: $0), description: $0.description ?? "", category: nil)
                || matches(name: $0.name, description: McpCatalog.purpose(for: $0.name) ?? "",
                           category: McpCatalog.categoryTitle(for: $0.name))
        }
    }

    /// Official skills not installed (and with no installed skill of that name), A–Z.
    var available: [OfficialSkill] {
        let names = Set((skills ?? []).map(\.name))
        return (official ?? []).filter { !$0.installed && !names.contains($0.name) }
            .filter { matchesSkill(name: $0.name, description: $0.description, category: $0.category) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func matches(_ skill: SkillInfo) -> Bool {
        matchesSkill(name: skill.name, description: skill.description, category: skill.category)
    }

    /// Find the words visible on the card as well as the gateway's name and description.
    func matchesSkill(name: String, description: String, category: String?, extra: [String] = []) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let fields = [name, description, category ?? "", SkillPresentation.title(name),
                      SkillPresentation.purpose(name, description: description), SkillPresentation.category(category)] + extra
        return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }

    private func matches(name: String, description: String, category: String?) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return [name, description, category ?? ""].contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    func setSkill(_ skill: SkillInfo, enabled: Bool) {
        guard let service, canEditSkills, !toggling.contains(skill.name),
              let row = skills?.first(where: { $0.name == skill.name }), row.enabled != enabled else { return }
        let scope = marketScope, profile = self.profile
        Haptics.play(.selection)
        flip(skill.name, enabled)
        work[profile, default: MarketWork()].toggling.insert(skill.name)
        Task {
            defer { work[profile]?.toggling.remove(skill.name) }
            do {
                try await service.setSkill(skill.name, enabled: enabled, profile: profile)
                invalidateSkills(for: profile)
                AppLog.trace("plugins", "skill \(skill.name) set enabled \(enabled)")
            } catch {
                guard marketScope == scope else { return }
                flip(skill.name, row.enabled)
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skill \(skill.name) set enabled \(enabled) failed: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Change \(SkillPresentation.title(skill.name))"), reason: reason,
                                     detail: "\(error)", from: presenter) { [weak self] in
                    guard let self, self.marketScope == scope else { return }
                    self.setSkill(row, enabled: enabled)
                }
                return
            }
            if marketScope == scope { await reloadSkills() }
        }
    }

    func flip(_ name: String, _ enabled: Bool) {
        guard let index = skills?.firstIndex(where: { $0.name == name }) else { return }
        skills?[index].enabled = enabled
    }

    func flipLocked(_ name: String, _ locked: Bool) {
        guard let index = skills?.firstIndex(where: { $0.name == name }) else { return }
        skills?[index].locked = locked
    }

    /// Lock/unlock a skill against agent edits (`PUT /api/skills/lock`, Hermes 0.23.4+).
    func setSkillLocked(_ skill: SkillInfo, locked: Bool) {
        guard let service, canEditSkills, !locking.contains(skill.name),
              let row = skills?.first(where: { $0.name == skill.name }), row.supportsLock, row.locked != locked else { return }
        let scope = marketScope, profile = self.profile
        Haptics.play(.selection)
        flipLocked(skill.name, locked)
        work[profile, default: MarketWork()].locking.insert(skill.name)
        Task {
            defer { work[profile]?.locking.remove(skill.name) }
            do {
                try await service.setSkillLocked(skill.name, locked: locked, profile: profile)
                invalidateSkills(for: profile)
                AppLog.trace("plugins", "skill \(skill.name) set locked \(locked)")
            } catch {
                guard marketScope == scope else { return }
                flipLocked(skill.name, row.locked)
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skill \(skill.name) set locked \(locked) failed: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t \(locked ? String(localized: "Lock") : String(localized: "Unlock")) \(SkillPresentation.title(skill.name))"),
                                     reason: reason, detail: "\(error)", from: presenter) { [weak self] in
                    guard let self, self.marketScope == scope else { return }
                    self.setSkillLocked(row, locked: locked)
                }
                return
            }
            if marketScope == scope { await reloadSkills() }
        }
    }

    /// Checks hub-installed skills for upstream updates (`GET /api/skills/hub/updates`, Hermes 0.23.2+).
    func checkSkillUpdates(silent: Bool = false) {
        guard let service, isMarketAccount, isConnected, !checkingSkillUpdates else { return }
        let scope = marketScope, profile = self.profile
        work[profile, default: MarketWork()].checking = true
        Task {
            defer { work[profile]?.checking = false }
            do {
                let updates = try await service.skillUpdates(profile)
                guard marketScope == scope else { return }
                skillUpdates = updates
                AppLog.trace("plugins", "skill updates \(AppLog.tag(profile)): \(updates.count)")
                if !silent {
                    if updates.isEmpty {
                        flash(String(localized: "All skills are up to date.")) { $0.skillsNotice = $1 } read: { $0.skillsNotice }
                    } else {
                        showInstalledSkills = true
                        InkBotAnnounce.say(String(localized: "\(Self.plural(updates.count, String(localized: "skill update"), String(localized: "skill updates"))) available."))
                    }
                }
            } catch {
                guard marketScope == scope else { return }
                if case let http as HTTPError = error, http.status == 404 || http.status == 405 {
                    if !silent {
                        FailureAlert.present(title: String(localized: "Skill Updates Not Available"),
                                             reason: String(localized: "This Hermes gateway doesn’t support checking for skill updates yet."),
                                             from: presenter)
                    }
                    return
                }
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skill updates check failed: \(reason)")
                if !silent {
                    FailureAlert.present(title: String(localized: "Couldn’t Check for Updates"), reason: reason, detail: "\(error)", from: presenter)
                }
            }
        }
    }

    /// Runs `POST /api/skills/hub/update` and polls the background action until completion.
    func updateAllSkills() {
        guard let service, isMarketAccount, isConnected, !readOnly, !updatingSkills else { return }
        let scope = marketScope, profile = self.profile
        work[profile, default: MarketWork()].updating = true
        let start = ContinuousClock.now
        AppLog.trace("plugins", "skills hub update started for \(AppLog.tag(profile))")
        Task {
            defer { work[profile]?.updating = false }
            var last: ActionStatus?
            do {
                for try await status in service.updateSkills(profile) { last = status }
            } catch {
                guard marketScope == scope else { return }
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skills hub update failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Update Skills"), reason: reason, detail: "\(error)", from: presenter)
                return
            }
            if last?.exitCode == 0 { invalidateSkills(for: profile) }
            guard marketScope == scope else { return }
            if last?.exitCode == 0 {
                AppLog.trace("plugins", "skills hub update ok in \(AppLog.ms(since: start)) ms")
                Haptics.play(.success)
                skillUpdates = []
                flash(String(localized: "Skills updated for new chats.")) { $0.skillsNotice = $1 } read: { $0.skillsNotice }
                await reloadSkills()
            } else {
                let tail = (last?.lines ?? []).suffix(3).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let reason = tail.isEmpty ? "The skill update didn’t finish." : tail
                AppLog.note("plugins", "skills hub update failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Update Skills"), reason: reason,
                                     detail: (last?.lines ?? []).suffix(40).joined(separator: "\n"), from: presenter)
            }
        }
    }

    /// [capabilities] §3.1: "Get" asks first, then an inline progress row follows the action.
    func install(_ skill: OfficialSkill) {
        guard canEditSkills, !running.contains(skill.identifier) else { return }
        let bot = botName, scope = marketScope
        TextPrompt.confirmPlain(title: String(localized: "Install \(SkillPresentation.title(skill.name)) for \(bot)?"),
                                message: String(localized: "\(bot) can use it in new chats. The gateway downloads it and checks it before it is installed."),
                                action: String(localized: "Install"), from: presenter) { [weak self] in
            guard let self, self.marketScope == scope, self.canEditSkills else { return }
            self.runInstall(skill)
        }
    }

    // MARK: [hub] The Skills Hub

    /// The search field's words, trimmed.
    var hubTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Results for what the field holds now: hub skills that aren't already offered under "Available from Hermes".
    var shownHub: [HubSkill]? {
        guard let hubResults, hubQuery == hubTerm else { return nil }
        let offered = Set((official ?? []).map(\.identifier))
        return hubResults.filter { !offered.contains($0.identifier) }
    }

    func hubIsInstalled(_ skill: HubSkill) -> Bool {
        hubInstalled.contains(skill.identifier) || (skills ?? []).contains { $0.name == skill.name }
    }

    func searchHub() {
        let term = hubTerm
        guard let service, isMarketAccount, isConnected, !term.isEmpty, !hubSearching else { return }
        let scope = marketScope, profile = self.profile
        hubSearching = true
        hubError = nil
        Task {
            defer { if marketScope == scope { hubSearching = false } }
            do {
                let found = try await service.searchHub(term, profile: profile)
                guard marketScope == scope, term == hubTerm else { return }
                hubResults = found.results
                hubInstalled = found.installed
                hubQuery = term
                InkBotAnnounce.say(found.results.isEmpty ? String(localized: "No matching skills found in the hub.")
                               : Self.plural(found.results.count, String(localized: "result"), String(localized: "results")))
                AppLog.trace("plugins", "hub search: \(found.results.count) results")
            } catch {
                guard marketScope == scope, term == hubTerm else { return }
                if case let http as HTTPError = error, http.status == 404 || http.status == 405 { hubUnsupported = true; return }
                hubError = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "hub search failed: \(hubError ?? "")")
            }
        }
    }

    /// "Get" on a hub result: asks first (saying so when the skill comes from the community), then installs it
    /// for this bot the way an official skill installs.
    func install(_ skill: HubSkill) {
        guard canEditSkills, !running.contains(skill.identifier) else { return }
        let bot = botName, scope = marketScope
        let source = skill.isCommunity
            ? String(localized: "A community author published this skill on \(skill.sourceWord). Review its contents before installing.")
            : String(localized: "Source: \(skill.sourceWord)")
        let review = String(localized: "\(bot) can use it in new chats. The gateway downloads it and checks it before it is installed.")
        TextPrompt.confirmPlain(title: String(localized: "Install \(SkillPresentation.title(skill.name)) for \(bot)?"),
                                message: [source, review].joined(separator: "\n\n"),
                                action: String(localized: "Install"), from: presenter) { [weak self] in
            guard let self, self.marketScope == scope, self.canEditSkills, !self.hubIsInstalled(skill) else { return }
            self.runInstall(OfficialSkill(name: skill.name, description: skill.description, identifier: skill.identifier, category: nil,
                                           installed: false)) { [weak self] in self?.hubInstalled.insert(skill.identifier) }
        }
    }

    func runInstall(_ skill: OfficialSkill, installed: (() -> Void)? = nil) {
        guard let service, isMarketAccount, !readOnly, isConnected, !running.contains(skill.identifier), !skill.installed,
              skills?.contains(where: { $0.name == skill.name }) != true,
              official?.contains(where: { $0.identifier == skill.identifier && $0.installed }) != true else { return }
        let scope = marketScope, profile = self.profile, bot = botName
        work[profile, default: MarketWork()].running.insert(skill.identifier)
        let notice = InstallNotice(profile: profile, identifier: skill.identifier, name: skill.name, bot: bot, done: false)
        installNotices.removeAll { $0.id == notice.id }
        installNotices.append(notice)
        InkBotAnnounce.say("\(notice.title). \(notice.message)")
        let start = ContinuousClock.now
        AppLog.trace("plugins", "skill install \(skill.name) for \(AppLog.tag(profile)) started")
        Task {
            defer { work[profile]?.running.remove(skill.identifier) }
            var last: ActionStatus?
            do {
                for try await status in service.install(skill.identifier, profile: profile) { last = status }
            } catch {
                // The gateway dropped mid-install: never report a failure that did not happen. Wait for the link, then
                // decide from whether the skill is installed now.
                if PagesREST.transportReason(error) != nil || !isConnected {
                    for _ in 0..<120 {
                        guard !isConnected && isMarketAccount && service === self.service else { break }
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    for _ in 0..<40 {
                        guard isMarketAccount, service === self.service else { break }
                        if let list = try? await service.skills(profile), list.contains(where: { $0.name == skill.name }) {
                            AppLog.trace("plugins", "skill install \(skill.name) ok after reconnect, in \(AppLog.ms(since: start)) ms")
                            finishInstall(notice, profile: profile)
                            if marketScope == scope {
                                installed?()
                                await reloadSkills()
                            }
                            return
                        }
                        try? await Task.sleep(for: .seconds(3))
                        if !isConnected { break }
                    }
                }
                installNotices.removeAll { $0.id == notice.id }
                guard marketScope == scope else { return }
                if case let http as HTTPError = error, http.status == 404, presenter?.view.window == nil { return }   // abandoned
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skill install \(skill.name) failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Install \(SkillPresentation.title(skill.name))"), reason: reason, detail: "\(error)",
                                     from: presenter)
                return
            }
            if let last, last.exitCode == 0 {
                AppLog.trace("plugins", "skill install \(skill.name) ok in \(AppLog.ms(since: start)) ms")
                finishInstall(notice, profile: profile)
                if marketScope == scope { installed?() }
            } else if let last {
                installNotices.removeAll { $0.id == notice.id }
                guard marketScope == scope else { return }
                if let blocked = CapabilitiesStore.installBlocked(last.lines) {
                    let reason = CapabilitiesStore.blockedMessage(findings: blocked.findings, unverified: blocked.unverified)
                    AppLog.note("plugins", "skill install \(skill.name) blocked after \(AppLog.ms(since: start)) ms: \(reason)")
                    FailureAlert.present(title: String(localized: "Couldn’t Install \(SkillPresentation.title(skill.name))"), reason: reason,
                                         detail: last.lines.suffix(20).joined(separator: "\n"), from: presenter)
                } else {
                    let tail = last.lines.suffix(3).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    let reason = tail.isEmpty ? "The install ended with code \(last.exitCode ?? -1)." : tail
                    AppLog.note("plugins", "skill install \(skill.name) failed after \(AppLog.ms(since: start)) ms, exit \(last.exitCode ?? -1): \(reason)")
                    FailureAlert.present(title: String(localized: "Couldn’t Install \(SkillPresentation.title(skill.name))"), reason: reason,
                                         detail: last.lines.suffix(40).joined(separator: "\n"), from: presenter)
                }
            } else {
                installNotices.removeAll { $0.id == notice.id }
                AppLog.note("plugins", "skill install \(skill.name) ended with no status after \(AppLog.ms(since: start)) ms")
            }
            if marketScope == scope { await reloadSkills() }
        }
    }

    private func finishInstall(_ notice: InstallNotice, profile: String) {
        invalidateSkills(for: profile)
        guard let index = installNotices.firstIndex(where: { $0.id == notice.id }) else { return }
        installNotices[index].done = true
        guard self.profile == profile, isMarketAccount else { return }
        Haptics.play(.success)
        let done = installNotices[index]
        InkBotAnnounce.say("\(done.title). \(done.message)")
    }

    /// The "Installed" row leaves 4 s after it was first on screen, or on a tap.
    func seen(_ notice: InstallNotice) {
        guard notice.done else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            installNotices.removeAll { $0.id == notice.id && $0.done }
        }
    }

    func uninstall(_ name: String, done: @escaping () -> Void) {
        guard let service, canEditSkills, !running.contains(name),
              skills?.contains(where: { $0.name == name && $0.provenance == "hub" }) == true else { return }
        let scope = marketScope, profile = self.profile
        work[profile, default: MarketWork()].running.insert(name)
        let start = ContinuousClock.now
        Task {
            defer { work[profile]?.running.remove(name) }
            var last: ActionStatus?
            do {
                for try await status in service.uninstall(name, profile: profile) { last = status }
            } catch {
                guard marketScope == scope else { return }
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "skill uninstall \(name) failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Uninstall \(name)"), reason: reason, detail: "\(error)", from: presenter)
                return
            }
            if last?.exitCode == 0 { invalidateSkills(for: profile) }
            guard marketScope == scope else { return }
            if last?.exitCode == 0 {
                AppLog.trace("plugins", "skill uninstall \(name) ok in \(AppLog.ms(since: start)) ms")
                Haptics.play(.success)
                done()
            } else {
                let tail = (last?.lines ?? []).suffix(3).joined(separator: "\n")
                let reason = tail.isEmpty ? "The uninstall didn’t finish." : tail
                AppLog.note("plugins", "skill uninstall \(name) failed after \(AppLog.ms(since: start)) ms: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Uninstall \(name)"), reason: reason,
                                     detail: (last?.lines ?? []).joined(separator: "\n"), from: presenter)
            }
            if marketScope == scope { await reloadSkills() }
        }
    }

    // MARK: Connectors

    private func seedConnectors() {
        // Marketplace also lists connectors through its Plugins model. A switch must
        // never filter the new agent’s catalog with the previous agent’s servers.
        servers = serverCache[profile] ?? (tab == .connectors ? store?.connectorLists?.servers(profile: profile) : nil)
        serversFromCache = servers != nil && !fresh("servers")
    }

    func reloadServers() async {
        guard let service else { return }
        guard isConnected else { waitForLink(); return }
        let profile = self.profile
        // A second reload on the same screen supersedes the pending response,
        // even when the shared read started only a few milliseconds ago.
        if serversLoading { store?.supersedeConnectorReads(profile) }
        serverRevision += 1
        let read = serverRevision
        func current() -> Bool { read == serverRevision && service === self.service && !Task.isCancelled }
        serversLoading = true
        defer { if read == serverRevision { serversLoading = false } }
        // [perf] Status is asked for alongside the list (recovery still runs ahead of the list, inside mcpServers).
        let statusRead = Task { try? await service.mcpStatus(profile) }
        do {
            let list = try await QueryRetry.read { try await service.mcpServers(profile) }      // [offline] §6.2
            guard current() else { statusRead.cancel(); return }
            // The configured list is ready for use even when status is slow. Never delay its first frame.
            servers = list
            serverCache[profile] = list
            serversFromCache = false
            serversError = nil
            stamp("servers", profile)

            var status = await statusRead.value
            guard current() else { return }
            if let early = status, list.contains(where: { early[$0.name] == nil }) {
                status = (try? await service.mcpStatus(profile)) ?? early   // recovery re-added a server after the early read
            }
            guard current() else { return }
            if let status { applyStatus(status) }
            AppLog.trace("connect", "connectors load \(AppLog.tag(profile)): \(list.count)")
        } catch {
            statusRead.cancel()
            guard current() else { return }
            serversFromCache = servers != nil
            serversError = CapabilitiesStore.detail(error)
            loadedAt["servers|\(profile)"] = nil
            if !isConnected { waitForLink() }
            AppLog.note("connect", "connectors load \(AppLog.tag(profile)) failed: \(CapabilitiesStore.detail(error))")
        }
    }

    /// On screen: status every 10 s (cached on the gateway; it never probes).
    private func startStatusTimer() {
        statusTimer?.cancel()
        // [offline] §6.9: every 30 s in Low Power Mode or when the phone is hot, re-armed when that changes.
        statusTimer = PowerPolls.loop(every: .seconds(10), floor: .zero) { [weak self] in
            guard let self, self.tab == .connectors, self.isConnected else { return }
            await self.refreshStatus()
        }
    }

    func refreshStatus() async {
        guard let service, servers != nil, !serversFromCache, !serversLoading else { return }
        let read = serverRevision
        guard let status = try? await service.mcpStatus(profile), read == serverRevision, service === self.service, !Task.isCancelled else { return }
        applyStatus(status)
    }

    /// Merge into the current list so a status reply cannot undo a switch tapped while it was in flight.
    private func applyStatus(_ status: [String: (status: String, tools: Int)]) {
        guard var list = servers else { return }
        for i in list.indices {
            if let row = status[list[i].name] { list[i].status = row.status; list[i].tools = row.tools }
        }
        ServerIssues.shared.report(profile: profile, servers: list)   // [capabilities] §8.2 (every poll: it holds the failure debounce)
        // [perf] An unchanged poll leaves the list alone, so the Connectors section is not diffed again every 10 s.
        if list != servers {
            servers = list
            serverCache[profile] = list
        }
    }

    func setMcp(_ server: McpServer, enabled: Bool) {
        guard let service, isConnected, !readOnly, !serversFromCache, serversError == nil,
              server.source != "plugin", !mcpToggling.contains(server.name) else { return }
        if !enabled { ServerIssues.shared.clear(profile: profile, name: server.name) }
        Haptics.play(.selection)
        setServer(server.name, enabled)
        mcpToggling.insert(server.name)
        let profile = self.profile
        Task { [self] in
            defer { mcpToggling.remove(server.name) }
            do {
                try await service.setMcp(server.name, enabled: enabled, profile: profile)
                AppLog.trace("connect", "connector \(server.name) set enabled \(enabled)")
            } catch {
                guard profile == self.profile, service === self.service else { return }
                setServer(server.name, server.enabled)
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("connect", "connector \(server.name) set enabled \(enabled) failed: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Change \(server.name)"), reason: reason, detail: "\(error)",
                                     from: presenter) { [weak self] in
                    guard let self, self.profile == profile, self.service === service,
                          let current = self.servers?.first(where: { $0.name == server.name }),
                          current.enabled != enabled else { return }
                    self.setMcp(current, enabled: enabled)
                }
                return
            }
            // A completed write invalidates the originating agent’s cached list even
            // when the user has already switched away.
            guard self.service === service else { return }
            serverCache[profile] = nil
            loadedAt["servers|\(profile)"] = nil
            if profile == self.profile { await reloadServers() }
        }
    }

    private func setServer(_ name: String, _ enabled: Bool) {
        guard let index = servers?.firstIndex(where: { $0.name == name }) else { return }
        servers?[index].enabled = enabled
    }
}
