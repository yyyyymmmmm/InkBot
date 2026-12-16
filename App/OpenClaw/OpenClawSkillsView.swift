// OpenClaw-native Skills & Tools hub: Installed skills (`skills.status`, `skills.update`, `skills.install`,
// `skills.securityVerdicts`, `skills.skillCard`, read-only `skills.curator.status`), ClawHub discovery
// (`skills.search`, `skills.detail`, `skills.install {source:"clawhub"}`), Skill Library (`skills.library.*`),
// and Tools catalog (`tools.catalog`, `tools.effective`).
// [openclaw-look] The page is laid out once from the look kit (OpenClawLookKit.swift): head, the hub tabs
// (Plugins · Skills · Skill workshop), the section pills, then cards. The Workshop section left for the hub tab.

import Observation
import SwiftUI
import UIKit

/// A small, memory-only preview of the inventory for this signed-in connection. Each page
/// checks permissions and refreshes the inventory before accepting changes to cached rows.
@MainActor
final class OCInventoryCache<Value> {
    private struct Entry {
        weak var client: (any GatewayClient)?
        let accountID: String
        let connectionID: String
        let scopes: Set<String>
        let agentID: String
        let expires: ContinuousClock.Instant
        let value: Value

        func matches(_ client: any GatewayClient, agentID: String) -> Bool {
            guard let handshake = client.openClawHandshakeInfo, handshake.isPopulated else { return false }
            return self.client === client && accountID == client.account.id && self.agentID == agentID
                && connectionID == handshake.connId && scopes == handshake.grantedScopes
        }
    }
    private var entries: [Entry] = []

    func value(for client: any GatewayClient, agentID: String = "") -> Value? {
        entries.removeAll { $0.client == nil || $0.expires <= .now }
        return entries.first { $0.matches(client, agentID: agentID) }?.value
    }

    func store(_ value: Value, for client: any GatewayClient, agentID: String = "") {
        guard let handshake = client.openClawHandshakeInfo, handshake.isPopulated else { return }
        entries.removeAll { $0.client == nil || $0.expires <= .now || $0.matches(client, agentID: agentID) }
        if entries.count >= 8 { entries.removeFirst() }
        entries.append(Entry(client: client, accountID: client.account.id, connectionID: handshake.connId,
                             scopes: handshake.grantedScopes, agentID: agentID,
                             expires: .now.advanced(by: .seconds(300)), value: value))
    }
}

@MainActor
enum OpenClawSkillsScreen {
    static func make(client: any GatewayClient, account: GatewayAccount, agentId: String? = nil) -> UIViewController {
        let model = OpenClawSkillsModel(client: client, account: account, agentId: agentId)
        let page = MorePageController(title: OpenClawPageTitle.skills, identifier: "openclaw.skills.page", OpenClawSkillsView(model: model))
        page.retained = [model]
        model.host = page
        model.openHub = { [weak page, weak model] tab in
            guard let model else { return }
            OCSkillsHub.open(tab, from: page, client: model.client, account: model.account,
                             agentId: model.selectedAgentId.isEmpty ? nil : model.selectedAgentId)
        }
        page.keyRefresh = { [weak model] in Task { await model?.loadAll() } }
        page.onAppear = { [weak model] in Task { await model?.loadAll() } }
        return page
    }
}

@MainActor @Observable
final class OpenClawSkillsModel {
    enum Tab: String, CaseIterable, Identifiable {
        case installed = "Installed"
        case discover = "ClawHub"
        case library = "Library"
        case tools = "Tools"
        var id: String { rawValue }
    }

    enum InstalledFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case ready = "Ready"
        case needsSetup = "Needs Setup"
        case disabled = "Disabled"
        var id: String { rawValue }
    }

    typealias InstallOption = OpenClawSkillsSupport.InstallOption
    typealias HubItem = OpenClawSkillsSupport.HubItem

    struct ProposalRow: Identifiable, Hashable {
        var id: String
        var title: String
        var skillName: String
        var kind: String
        var status: String
        var scanState: String
        var revisionHash: String?
        var degradedState: String?
    }

    struct LibraryRow: Identifiable, Hashable {
        var id: String
        var slug: String
        var ownerLabel: String
        var description: String
        var revision: String
        var shared: Bool
        var enabled: Bool
        var canEdit: Bool
    }

    struct SecurityVerdict: Equatable {
        var decision: String
        var securityStatus: String?
        var securityPassed: Bool?
        var reasons: [String]
        var auditUrl: String?
    }

    struct SkillItem: Identifiable, Hashable {
        var id: String
        var skillKey: String
        var name: String
        var description: String
        var emoji: String?
        var source: String
        var filePath: String?
        var homepage: String?
        var enabled: Bool
        var eligible: Bool
        var always: Bool
        var blockedByAllowlist: Bool
        var blockedByAgentFilter: Bool
        var platformIncompatible: Bool
        var primaryEnv: String?
        var missing: OpenClawSkillsSupport.MissingRequirements
        var allInstallOptions: [InstallOption]
        var clawhubSlug: String?
        var clawhubVersion: String?
        var clawhubStatus: String?
        var hasSkillCard: Bool

        var matchingInstallOptions: [InstallOption] {
            OpenClawSkillsSupport.matchingInstallOptions(allInstallOptions, missing: missing)
        }
    }

    struct ClawHubDetail: Identifiable {
        var id: String { installRef }
        var installRef: String
        var slug: String
        var displayName: String
        var summary: String
        var ownerHandle: String?
        var latestVersion: String?
        var changelog: String?
        var securitySummary: String?
        var warnings: [String]
    }

    struct LibraryFileDraft: Identifiable, Hashable {
        var id: String { path }
        var path: String
        var content: String
        var executable: Bool
        var isExistingUnchanged: Bool
    }

    struct LibraryDetail: Identifiable {
        var id: String { skillId }
        var skillId: String
        var slug: String
        var revision: String
        var shared: Bool
        var enabled: Bool
        var canEdit: Bool
        var content: String
        var files: [LibraryFileDraft]
        var revisions: [String]
    }

    struct ToolParam: Identifiable, Hashable {
        var id: String { name }
        var name: String
        var type: String?
        var required: Bool
        var description: String?
    }

    struct ToolGroup: Identifiable, Hashable {
        var id: String
        var label: String
        var source: String
        var pluginId: String?
        var tools: [ToolItem]
    }

    struct ToolItem: Identifiable, Hashable {
        var id: String
        var label: String
        var description: String
        var fullDescription: String?
        var risk: String?
        var optional: Bool
        var tags: [String]
        var deniedBySession: Bool
        var parameters: [ToolParam]
        var defaultProfiles: [String]

        var hasDetails: Bool {
            !parameters.isEmpty || (fullDescription != nil && fullDescription != description)
        }

        var summary: String {
            var parts: [String] = []
            if !parameters.isEmpty { parts.append(parameters.count == 1 ? "1 parameter" : "\(parameters.count) parameters") }
            if !defaultProfiles.isEmpty { parts.append(defaultProfiles.joined(separator: ", ")) }
            if !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
            return parts.joined(separator: " · ")
        }
    }

    @ObservationIgnored let client: any GatewayClient
    @ObservationIgnored let account: GatewayAccount
    @ObservationIgnored let authBrowser = OpenClawAuthBrowser()
    @ObservationIgnored weak var host: UIViewController?
    @ObservationIgnored private var pendingExample: (agent: String, skill: String, prompt: String)?
    private var verifiedAgent: String?
    /// A tap on another hub tab (Plugins, Skill workshop): the page's host swaps this page for that one.
    @ObservationIgnored var openHub: ((OCSkillsHubTab) -> Void)?

    var selectedAgentId: String {
        didSet {
            guard oldValue != selectedAgentId else { return }
            detailSkill = nil
            pendingExample = nil
            verifiedAgent = nil
            detailClawHub = nil
            detailSkillCardMarkdown = nil
            editingLibraryDetail = nil
            libraryEntries = []
            libraryError = nil
            restoreInventory()
            securityVerdictsBySlug = [:]
            proposals = []
            effectiveSessionChoices = []
            selectedEffectiveSessionKey = ""
            librarySessionKey = ""
            libraryDefaultNotice = nil
            pinnedLibraryIds = []
            toolGroups = []
            toolProfiles = []
            effectiveToolNotices = []
            toolsError = nil
            toolsLoading = false
            sessionListError = nil
            toolsRequest += 1
            libraryRequest += 1
            inventoryRequest += 1
            loading = true
        }
    }
    private static let inventoryCache = OCInventoryCache<[SkillItem]>()
    private static let featuredCache = OCInventoryCache<[HubItem]>()
    @ObservationIgnored private var inventoryRequest = 0
    private(set) var inventoryVerified = false
    private(set) var inventoryLoading = true
    private(set) var inventoryError: String?
    @ObservationIgnored private var libraryRequest = 0
    @ObservationIgnored private var toolsRequest = 0
    private var defaultAgentID: String?
    var toolsLoading = false
    var toolsError: String?
    var sessionListError: String?
    var availableAgentIds: [String] = []

    private var selectedTab: Tab?
    var tab: Tab {
        get { selectedTab ?? .installed }
        set { selectedTab = newValue }
    }
    var installedFilter: InstalledFilter = .all
    var librarySearch = ""
    var toolSearch = ""

    var skills: [SkillItem] = []
    var securityVerdictsBySlug: [String: SecurityVerdict] = [:]
    var curatorCountsSummary: String?
    var hubResults: [HubItem] = []
    var proposals: [ProposalRow] = []

    // Library
    var libraryScope = "all" // all | mine | team
    var libraryEntries: [LibraryRow] = []
    private(set) var libraryError: String?
    var libraryDefaultNotice: String?
    var librarySessionKey = "" {
        didSet {
            if oldValue != librarySessionKey {
                pinnedLibraryIds = []
                libraryDefaultNotice = nil
            }
        }
    }
    var pinnedLibraryIds: Set<String> = []

    // Tools (`tools.catalog` & `tools.effective`)
    var toolProfiles: [String] = []
    var toolGroups: [ToolGroup] = []
    var effectiveSessionChoices: [(key: String, label: String)] = []
    var selectedEffectiveSessionKey = ""
    var effectiveToolNotices: [String] = []

    var searchQuery = "" {
        didSet {
            if hubQuery.isEmpty, let featured = Self.featuredCache.value(for: client) {
                hubResults = featured
                displayedHubQuery = ""
                hubError = nil
            }
        }
    }
    var hubQuery: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private(set) var displayedHubQuery: String?
    private(set) var hubError: String?
    @ObservationIgnored private var hubRequest = 0
    var loading = true
    var searchingHub = false
    var busyKey: String?
    var errorMessage: String?
    var noticeMessage: String?

    // Sheets
    var detailSkill: SkillItem?
    var detailSkillCardMarkdown: String?
    var detailSkillCardError: String?
    var detailClawHub: HubItem?
    var editingLibraryDetail: LibraryDetail?
    var showCreateLibrarySheet = false
    var newLibrarySlug = ""
    var newLibraryContent = "# My Skill\n\nDescribe when and how the agent should use this skill.\n"

    init(client: any GatewayClient, account: GatewayAccount, agentId: String? = nil) {
        self.client = client
        self.account = account
        self.selectedAgentId = agentId ?? ""
        restoreInventory()
        if let featured = Self.featuredCache.value(for: client) {
            hubResults = featured
            displayedHubQuery = ""
        }
    }

    private var inventoryAgentID: String {
        selectedAgentId.isEmpty ? OpenClawTranslation.agentId(fromSessionKey: client.openClawDefaultSessionKey) : selectedAgentId
    }

    private func storePreview(for agentID: String) {
        let rows = skills.map { skill in
            var row = skill
            row.filePath = nil
            row.homepage = nil
            row.primaryEnv = nil
            row.allInstallOptions = []
            return row
        }
        Self.inventoryCache.store(rows, for: client, agentID: agentID)
    }

    private func restoreInventory() {
        let cached = Self.inventoryCache.value(for: client, agentID: inventoryAgentID)
        skills = cached ?? []
        inventoryVerified = false
        inventoryLoading = true
        inventoryError = nil
        if tab == .installed || tab == .discover {
            selectedTab = cached.map { $0.isEmpty ? .discover : .installed }
        }
    }

    var canManageInstalled: Bool { inventoryVerified && isAdmin }

    var handshake: OpenClawHandshakeInfo? { client.openClawHandshakeInfo }

    var isAdmin: Bool {
        guard let h = handshake, h.isPopulated else { return true }
        return h.hasScope("operator.admin", method: "skills.update")
    }

    var canWrite: Bool {
        guard let h = handshake, h.isPopulated else { return true }
        return h.hasScope("operator.write", method: "skills.library.save")
    }

    var filteredSkills: [SkillItem] {
        let q = hubQuery.lowercased()
        return skills.filter { s in
            // A cross-tab search is independent of the installed tab's current filter.
            switch q.isEmpty ? installedFilter : .all {
            case .all: break
            case .ready: if !s.enabled || !s.eligible { return false }
            case .needsSetup: if !s.enabled || s.eligible { return false }
            case .disabled: if s.enabled { return false }
            }
            if !q.isEmpty {
                let hay = "\(s.displayTitle) \(s.name) \(s.skillKey) \(s.purpose) \(s.description) \(s.source) \(s.sourceTitle)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// How many installed skills a filter chip stands for.
    func count(_ filter: InstalledFilter) -> Int {
        switch filter {
        case .all: skills.count
        case .ready: skills.count(where: { $0.enabled && $0.eligible })
        case .needsSetup: skills.count(where: { $0.enabled && !$0.eligible })
        case .disabled: skills.count(where: { !$0.enabled })
        }
    }

    /// The library entries the page's search field leaves.
    var visibleLibraryEntries: [LibraryRow] {
        let q = librarySearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return libraryEntries }
        return libraryEntries.filter { "\($0.slug) \($0.description) \($0.ownerLabel)".lowercased().contains(q) }
    }

    /// The tool groups the page's search field leaves (a group stays while one of its tools matches).
    var visibleToolGroups: [ToolGroup] {
        let q = toolSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return toolGroups }
        return toolGroups.compactMap { group in
            if [group.id, group.label, group.source, group.pluginId ?? ""].contains(where: { $0.localizedCaseInsensitiveContains(q) }) {
                return group
            }
            var kept = group
            kept.tools = group.tools.filter { "\($0.label) \($0.id) \($0.description) \($0.tags.joined(separator: " "))".lowercased().contains(q) }
            return kept.tools.isEmpty ? nil : kept
        }
    }

    func openExternalURL(_ raw: String) {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return }
        authBrowser.open(url)
    }

    // MARK: Load All

    func loadAll() async {
        inventoryRequest += 1
        let request = inventoryRequest
        loading = true
        errorMessage = nil
        defer { if request == inventoryRequest { loading = false } }

        // The agent picker, optional telemetry and library mustn't delay rendering skills.status.
        inventoryLoading = true
        inventoryError = nil
        let params: JSONValue = selectedAgentId.isEmpty ? .object([:]) : ["agentId": .string(selectedAgentId)]
        async let inventory: Void = loadInventory(params: params, request: request)
        async let tools: Void = loadAgentsAndTools(request: request)
        async let verdicts: Void = loadVerdicts(params: params, request: request)
        async let curator: Void = loadCurator(request: request)
        await loadLibrary()
        _ = await (inventory, tools, verdicts, curator)
    }

    private func loadInventory(params: JSONValue, request: Int) async {
        defer { if request == inventoryRequest { inventoryLoading = false } }
        do {
            let status = try await client.openClawNativeRequest("skills.status", params: params, timeout: .seconds(20))
            guard request == inventoryRequest, !Task.isCancelled else { return }
            let agent = RosterText.trimmed(status["agentId"]) ?? inventoryAgentID
            guard status["skills"]?.array != nil, selectedAgentId.isEmpty || agent == selectedAgentId else {
                throw MenusError(String(localized: "Couldn’t load skills."))
            }
            parseSkills(status)
            inventoryVerified = true
            verifiedAgent = RosterText.trimmed(status["agentId"]) ?? (selectedAgentId.isEmpty ? nil : selectedAgentId)
            storePreview(for: agent)
            if selectedTab == nil { selectedTab = skills.isEmpty ? .discover : .installed }
            if let detailSkill, !skills.contains(where: { $0.id == detailSkill.id }) { self.detailSkill = nil }
        } catch {
            guard request == inventoryRequest, !Task.isCancelled else { return }
            inventoryVerified = false
            inventoryError = OpenClawErrors.message(for: error)
        }
    }

    private func loadAgentsAndTools(request: Int) async {
        if let agents = try? await client.openClawNativeRequest("agents.list", params: .object([:]), timeout: .seconds(10)) {
            guard request == inventoryRequest else { return }
            defaultAgentID = RosterText.trimmed(agents["defaultId"])
            availableAgentIds = (agents["agents"]?.array ?? []).compactMap { RosterText.trimmed($0["id"]) }
        }

        guard request == inventoryRequest, !Task.isCancelled else { return }
        await loadTools(refreshSessions: true)
    }

    private func loadVerdicts(params: JSONValue, request: Int) async {
        // Security verdicts (`skills.securityVerdicts`)
        if let verdicts = try? await client.openClawNativeRequest("skills.securityVerdicts", params: params, timeout: .seconds(15)) {
            guard request == inventoryRequest, !Task.isCancelled else { return }
            var map: [String: SecurityVerdict] = [:]
            for item in verdicts["items"]?.array ?? [] {
                guard let slug = RosterText.trimmed(item["slug"]) ?? RosterText.trimmed(item["requestedSlug"]) else { continue }
                map[slug] = SecurityVerdict(
                    decision: item["decision"]?.string ?? "unknown",
                    securityStatus: RosterText.trimmed(item["securityStatus"]),
                    securityPassed: item["securityPassed"]?.bool,
                    reasons: (item["reasons"]?.array ?? []).compactMap(\.string),
                    auditUrl: RosterText.trimmed(item["securityAuditUrl"]) ?? RosterText.trimmed(item["skillUrl"])
                )
            }
            securityVerdictsBySlug = map
        }
    }

    private func loadCurator(request: Int) async {
        // Read-only Curator telemetry (NO retired pin/unpin/restore!)
        if let cur = try? await client.openClawNativeRequest("skills.curator.status", params: .object([:]), timeout: .seconds(10)),
           let counts = cur["counts"]?.object {
            guard request == inventoryRequest else { return }
            let active = counts["active"]?.int ?? 0
            let stale = counts["stale"]?.int ?? 0
            let archived = counts["archived"]?.int ?? 0
            let overlaps = cur["overlaps"]?.array?.count ?? 0
            // Nothing to say when every figure is zero.
            curatorCountsSummary = active + stale + archived + overlaps == 0 ? nil
                : "Curator: \(active) active · \(stale) stale · \(archived) archived"
                    + (overlaps > 0 ? " · \(overlaps) \(overlaps == 1 ? "overlap" : "overlaps")" : "")
        }
    }

    func loadLibrary() async {
        libraryRequest += 1
        let request = libraryRequest
        libraryError = nil
        let scope = libraryScope
        let session = librarySessionKey
        var params: [String: JSONValue] = ["scope": .string(libraryScope)]
        if !librarySessionKey.isEmpty { params["sessionKey"] = .string(librarySessionKey) }
        do {
            let lib = try await client.openClawNativeRequest("skills.library.list", params: .object(params), timeout: .seconds(15))
            guard request == libraryRequest, scope == libraryScope, session == librarySessionKey, !Task.isCancelled else { return }
            libraryDefaultNotice = RosterText.trimmed(lib["defaultSelectionNotice"])
            pinnedLibraryIds = Set((lib["session"]?["selections"]?.array ?? []).compactMap { $0["skillId"]?.string })
            libraryEntries = (lib["entries"]?.array ?? []).compactMap { e in
                guard let id = RosterText.trimmed(e["skillId"]) else { return nil }
                if e["removed"]?.bool == true { return nil }
                // Display `slug` (NOT internal command ID `name` `s_<slug>_<20hex>`!)
                let slug = RosterText.trimmed(e["slug"]) ?? id
                return LibraryRow(
                    id: id,
                    slug: slug,
                    ownerLabel: RosterText.trimmed(e["ownerLabel"]) ?? "",
                    description: e["description"]?.string ?? "",
                    revision: e["revision"]?.string ?? "",
                    shared: e["shared"]?.bool ?? false,
                    enabled: e["enabled"]?.bool ?? true,
                    canEdit: e["canEdit"]?.bool ?? false
                )
            }
        } catch {
            guard request == libraryRequest, scope == libraryScope, session == librarySessionKey, !Task.isCancelled else { return }
            pinnedLibraryIds = []
            libraryEntries = []
            libraryDefaultNotice = nil
            if !OpenClawErrors.isUnknownMethod(error) { libraryError = OpenClawErrors.message(for: error) }
        }
    }

    func loadProposals() async {
        var params: [String: JSONValue] = [:]
        if !selectedAgentId.isEmpty { params["agentId"] = .string(selectedAgentId) }
        do {
            let prop = try await client.openClawNativeRequest("skills.proposals.list", params: .object(params), timeout: .seconds(15))
            proposals = (prop["proposals"]?.array ?? []).compactMap { p in
                guard let id = p["id"]?.string else { return nil }
                return ProposalRow(
                    id: id,
                    title: RosterText.trimmed(p["title"]) ?? RosterText.trimmed(p["skillName"]) ?? id,
                    skillName: p["skillName"]?.string ?? "",
                    kind: p["kind"]?.string ?? "update",
                    status: p["status"]?.string ?? "pending",
                    scanState: p["scanState"]?.string ?? "pending",
                    revisionHash: RosterText.trimmed(p["revisionHash"]),
                    degradedState: RosterText.trimmed(p["degradedState"])
                )
            }
        } catch let err where !OpenClawErrors.isUnknownMethod(err) {
            errorMessage = OpenClawErrors.message(for: err)
        } catch {}
    }

    private func loadSessionChoices(agent: String, request: Int) async {
        do {
            let reply = try await client.openClawNativeRequest("sessions.list", params: [
                "rowMode": "compact", "limit": 30, "includeDerivedTitles": true, "agentId": .string(agent),
            ], timeout: .seconds(10))
            guard toolsRequest == request, !Task.isCancelled else { return }
            guard let rows = reply["sessions"]?.array else { throw MenusError("Couldn’t read the session list.") }
            var seen = Set<String>()
            var choices: [(key: String, label: String)] = rows.compactMap { row in
                guard let key = RosterText.trimmed(row["key"]) ?? RosterText.trimmed(row["sessionKey"]),
                      OpenClawTranslation.agentId(fromSessionKey: key, fallback: agent) == agent,
                      (RosterText.trimmed(row["agentId"]) ?? agent) == agent, seen.insert(key).inserted else { return nil }
                let label = RosterText.trimmed(row["customName"]) ?? RosterText.trimmed(row["label"])
                    ?? RosterText.trimmed(row["displayName"]) ?? RosterText.trimmed(row["derivedTitle"]) ?? key
                return (key, label)
            }
            // A selected session can fall outside the gateway’s most recent page.
            for choice in effectiveSessionChoices where choice.key == selectedEffectiveSessionKey || choice.key == librarySessionKey {
                if seen.insert(choice.key).inserted { choices.append(choice) }
            }
            effectiveSessionChoices = choices
            sessionListError = nil
        } catch {
            guard toolsRequest == request, !Task.isCancelled else { return }
            sessionListError = "Sessions couldn’t load. " + OpenClawErrors.message(for: error)
        }
    }

    func loadTools(refreshSessions: Bool = false) async {
        toolsRequest += 1
        let request = toolsRequest
        let agent = selectedAgentId.isEmpty
            ? defaultAgentID ?? OpenClawTranslation.agentId(fromSessionKey: client.openClawDefaultSessionKey)
            : selectedAgentId
        let session = selectedEffectiveSessionKey
        toolsLoading = true
        toolsError = nil
        effectiveToolNotices = []
        toolProfiles = []
        toolGroups = []
        defer { if request == toolsRequest { toolsLoading = false } }
        if refreshSessions || effectiveSessionChoices.isEmpty {
            await loadSessionChoices(agent: agent, request: request)
        }
        guard request == toolsRequest, session == selectedEffectiveSessionKey, !Task.isCancelled else { return }
        let catalog = session.isEmpty
        var params: [String: JSONValue] = catalog ? ["includePlugins": true] : ["sessionKey": .string(session)]
        if !selectedAgentId.isEmpty { params["agentId"] = .string(agent) }
        do {
            let tools = try await client.openClawNativeRequest(catalog ? "tools.catalog" : "tools.effective",
                                                              params: .object(params), timeout: .seconds(20))
            guard request == toolsRequest, session == selectedEffectiveSessionKey, !Task.isCancelled else { return }
            guard tools["groups"]?.array != nil, (RosterText.trimmed(tools["agentId"]) ?? agent) == agent else {
                throw MenusError("The gateway didn’t return tools for this agent.")
            }
            if catalog {
                toolProfiles = (tools["profiles"]?.array ?? []).compactMap { RosterText.trimmed($0["label"]) ?? RosterText.trimmed($0["id"]) }
            } else {
                toolProfiles = [RosterText.trimmed(tools["profile"])].compactMap { $0 }
                effectiveToolNotices = (tools["notices"]?.array ?? []).compactMap { RosterText.trimmed($0) ?? RosterText.trimmed($0["message"]) }
            }
            parseTools(tools)
        } catch {
            guard request == toolsRequest, session == selectedEffectiveSessionKey, !Task.isCancelled else { return }
            let reason = catalog ? "The tool catalog couldn’t load. " : "Session tools couldn’t load. "
            toolsError = reason + OpenClawErrors.message(for: error)
        }
    }

    // MARK: Skill Mutations & Detail

    /// Resolve the window that owns this page. A different app window may have another account.
    private var chatApp: AppModel? {
        guard let host, let navigation = host.navigationController, navigation.topViewController === host,
              let app = AppRoot.tabs(navigation.viewIfLoaded?.window)?.services as? AppModel,
              app.client === client, app.account?.id == account.id, app.connection == .ready, !app.readOnlyGateway else { return nil }
        return app
    }

    func exampleAgent(for skill: SkillItem) -> String? {
        guard !DeviceWord.isMac, inventoryVerified, skill.isReady, !skill.blockedByAgentFilter, !skill.blockedByAllowlist,
              let agent = verifiedAgent ?? defaultAgentID,
              chatApp?.bots.contains(where: { $0.id == agent }) == true else { return nil }
        return agent
    }

    func prepareExample(for skill: SkillItem, prompt: String) {
        guard busyKey == nil, let agent = exampleAgent(for: skill) else { return }
        pendingExample = (agent, skill.id, prompt)
        detailSkill = nil
    }

    func skillSheetDismissed() {
        guard let pending = pendingExample else { return }
        pendingExample = nil
        guard let skill = skills.first(where: { $0.id == pending.skill }),
              exampleAgent(for: skill) == pending.agent, let app = chatApp, let navigation = host?.navigationController else {
            errorMessage = String(localized: "Couldn’t Start a New Chat")
            return
        }
        SettingsRouter(services: app, navigation: navigation).tryConnectorInChat(profile: pending.agent, prompt: pending.prompt)
    }

    func openSkillDetail(_ skill: SkillItem) {
        detailSkill = skill
        detailSkillCardMarkdown = nil
        detailSkillCardError = nil
        if skill.hasSkillCard {
            Task { await loadSkillCard(for: skill) }
        }
    }

    func loadSkillCard(for skill: SkillItem) async {
        let requestedAgent = selectedAgentId
        detailSkillCardError = nil
        var params: [String: JSONValue] = ["skillKey": .string(skill.skillKey)]
        if !selectedAgentId.isEmpty { params["agentId"] = .string(selectedAgentId) }
        do {
            let res = try await client.openClawNativeRequest("skills.skillCard", params: .object(params), timeout: .seconds(15))
            guard requestedAgent == selectedAgentId, detailSkill?.skillKey == skill.skillKey else { return }
            if let content = res["content"]?.string, !content.isEmpty {
                detailSkillCardMarkdown = content
            } else {
                detailSkillCardError = "The gateway returned an empty skill card."
            }
        } catch {
            guard requestedAgent == selectedAgentId, detailSkill?.skillKey == skill.skillKey else { return }
            detailSkillCardError = OpenClawErrors.message(for: error)
        }
    }

    func toggle(_ skill: SkillItem, enabled: Bool) async {
        busyKey = skill.skillKey
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        let agent = selectedAgentId
        let params = OpenClawSkillsSupport.buildConfigUpdateParams(skillKey: skill.skillKey, enabled: enabled)
        do {
            _ = try await client.openClawNativeRequest("skills.update", params: params, timeout: .seconds(20))
            if agent == selectedAgentId, let idx = skills.firstIndex(where: { $0.id == skill.id }) {
                skills[idx].enabled = enabled
                storePreview(for: selectedAgentId.isEmpty ? defaultAgentID ?? inventoryAgentID : selectedAgentId)
            }
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func saveSkillConfig(for skill: SkillItem, apiKey: String?, env: [String: String]?) async {
        busyKey = skill.skillKey
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        let params = OpenClawSkillsSupport.buildConfigUpdateParams(skillKey: skill.skillKey, apiKey: apiKey, env: env)
        do {
            _ = try await client.openClawNativeRequest("skills.update", params: params, timeout: .seconds(20))
            if apiKey == "" {
                noticeMessage = String(localized: "Removed stored API key for \(skill.name).")
            } else {
                noticeMessage = String(localized: "Updated configuration for \(skill.name).")
            }
            await loadAll()
            if let refreshed = skills.first(where: { $0.id == skill.id }) { detailSkill = refreshed }
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func runLocalInstall(skill: SkillItem, option: InstallOption) async {
        busyKey = skill.skillKey
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        var params: [String: JSONValue] = [
            "name": .string(skill.name),
            "installId": .string(option.id),
            "timeoutMs": .number(90_000),
        ]
        if !selectedAgentId.isEmpty { params["agentId"] = .string(selectedAgentId) }
        do {
            let res = try await client.openClawNativeRequest("skills.install", params: .object(params), timeout: .seconds(95))
            noticeMessage = res["message"]?.string ?? "Installed \(skill.name)."
            await loadAll()
        } catch let err as RPCError where err.isTimeout {
            noticeMessage = String(localized: "Install for \(skill.name) is still running on the gateway. Pull to refresh shortly.")
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func updateClawHubSkills(slug: String? = nil, all: Bool = false) async {
        busyKey = slug ?? "__update_all__"
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        guard let params = OpenClawSkillsSupport.buildClawHubUpdateParams(
            agentId: selectedAgentId.isEmpty ? nil : selectedAgentId,
            slug: slug,
            all: all
        ) else {
            errorMessage = String(localized: "Specify a skill slug or choose Update All.")
            return
        }
        do {
            _ = try await client.openClawNativeRequest("skills.update", params: params, timeout: .seconds(90))
            noticeMessage = all ? "Updated ClawHub skills." : "Updated \(slug ?? "skill")."
            await loadAll()
        } catch let err as RPCError where err.isTimeout {
            noticeMessage = String(localized: "ClawHub update is still running on the gateway. Pull to refresh shortly.")
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    // MARK: ClawHub Discovery & Detail

    func searchHub() async {
        hubRequest += 1
        let request = hubRequest
        let q = hubQuery
        searchingHub = true
        hubError = nil
        defer { if request == hubRequest { searchingHub = false } }
        var params: [String: JSONValue] = ["limit": .number(30)]
        if !q.isEmpty { params["query"] = .string(q) }
        do {
            let res = try await client.openClawNativeRequest("skills.search", params: .object(params), timeout: .seconds(20))
            guard request == hubRequest, q == hubQuery, !Task.isCancelled else { return }
            displayedHubQuery = q
            hubResults = OpenClawSkillsSupport.parseHubResults(res["results"]?.array ?? [])
            if q.isEmpty { Self.featuredCache.store(hubResults, for: client) }
        } catch {
            guard request == hubRequest, q == hubQuery, !Task.isCancelled else { return }
            if displayedHubQuery != q { hubResults = [] }
            displayedHubQuery = q
            hubError = OpenClawErrors.message(for: error)
        }
    }

    func fetchClawHubDetail(_ item: HubItem) async throws -> ClawHubDetail {
        guard item.canFetchDetail else {
            throw MenusError(String(localized: "External or install-only skills do not provide a ClawHub detail card; use Install directly."))
        }
        var params: [String: JSONValue] = ["slug": .string(item.installRef)]
        if let v = item.version, !v.isEmpty { params["version"] = .string(v) }
        let res = try await client.openClawNativeRequest("skills.detail", params: .object(params), timeout: .seconds(20))
        let skillObj = res["skill"]
        let secStatus = RosterText.trimmed(res["security"]?["status"]) ?? RosterText.trimmed(res["moderation"]?["status"])
        return ClawHubDetail(
            installRef: RosterText.trimmed(res["installRef"]) ?? item.installRef,
            slug: item.slug,
            displayName: RosterText.trimmed(skillObj?["displayName"]) ?? item.displayName,
            summary: RosterText.trimmed(skillObj?["summary"]) ?? item.summary,
            ownerHandle: RosterText.trimmed(res["owner"]?["handle"]) ?? item.ownerHandle,
            latestVersion: RosterText.trimmed(res["latestVersion"]?["version"]) ?? item.version,
            changelog: RosterText.trimmed(res["latestVersion"]?["changelog"]) ?? RosterText.trimmed(res["selectedRelease"]?["changelog"]),
            securitySummary: secStatus,
            warnings: (res["warnings"]?.array ?? []).compactMap(\.string)
        )
    }

    func installFromClawHub(_ item: HubItem) async {
        guard isAdmin, busyKey == nil else { return }
        let agent = selectedAgentId
        let sourceID = detailClawHub?.installRef
        busyKey = item.installRef
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        let params = OpenClawSkillsSupport.buildClawHubInstallParams(
            installRef: item.installRef,
            version: item.version,
            agentId: selectedAgentId.isEmpty ? nil : selectedAgentId,
            timeoutMs: 90_000
        )
        do {
            let res = try await client.openClawNativeRequest("skills.install", params: params, timeout: .seconds(95))
            guard agent == selectedAgentId else { return }
            noticeMessage = res["message"]?.string ?? String(localized: "Installed \(item.displayName).")
            if let sourceID, detailClawHub?.installRef == sourceID {
                detailClawHub = nil
                searchQuery = ""
                installedFilter = .all
                tab = .installed
            }
            await loadAll()
        } catch let err as RPCError where err.isTimeout {
            noticeMessage = String(localized: "Installing \(item.displayName) is still running on the gateway. Pull to refresh shortly.")
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func importClawHubToLibrary(installRef: String, slug: String, version: String?) async {
        guard canWrite, busyKey == nil else { return }
        let cleanSlug = slug.lowercased().replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard OpenClawSkillsSupport.isValidLibrarySlug(cleanSlug) else {
            errorMessage = String(localized: "Invalid Skill Library slug \"\(cleanSlug)\".")
            return
        }
        busyKey = installRef
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        var src: [String: JSONValue] = ["kind": .string("clawhub"), "slug": .string(installRef)]
        if let version, !version.isEmpty { src["version"] = .string(version) }
        do {
            _ = try await client.openClawNativeRequest("skills.library.import", params: .object([
                "slug": .string(cleanSlug),
                "source": .object(src),
            ]), timeout: .seconds(45))
            noticeMessage = String(localized: "Imported \"\(cleanSlug)\" into Skill Library.")
            detailClawHub = nil
            await loadLibrary()
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    // MARK: Skill Library CRUD & Activation

    func openLibraryEntry(_ row: LibraryRow) async {
        busyKey = row.id
        errorMessage = nil
        defer { busyKey = nil }
        var params: [String: JSONValue] = ["skillId": .string(row.id)]
        if !librarySessionKey.isEmpty { params["sessionKey"] = .string(librarySessionKey) }
        do {
            let res = try await client.openClawNativeRequest("skills.library.read", params: .object(params), timeout: .seconds(15))
            let entry = res["entry"]
            let files: [LibraryFileDraft] = (res["files"]?.array ?? []).compactMap { f in
                guard let path = RosterText.trimmed(f["path"]) else { return nil }
                return LibraryFileDraft(
                    path: path,
                    content: f["content"]?.string ?? "",
                    executable: f["executable"]?.bool ?? false,
                    isExistingUnchanged: true
                )
            }
            let revs = (res["revisions"]?.array ?? []).compactMap { RosterText.trimmed($0["revision"]) }
            editingLibraryDetail = LibraryDetail(
                skillId: row.id,
                slug: RosterText.trimmed(entry?["slug"]) ?? row.slug,
                revision: RosterText.trimmed(entry?["revision"]) ?? row.revision,
                shared: entry?["shared"]?.bool ?? row.shared,
                enabled: entry?["enabled"]?.bool ?? row.enabled,
                canEdit: entry?["canEdit"]?.bool ?? row.canEdit,
                content: res["content"]?.string ?? "",
                files: files,
                revisions: revs
            )
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func createLibrarySkill() async {
        let slug = newLibrarySlug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let content = newLibraryContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard OpenClawSkillsSupport.isValidLibrarySlug(slug), !content.isEmpty else {
            errorMessage = String(localized: "Slug must match [a-z0-9][a-z0-9-]{0,62} and content must not be empty.")
            return
        }
        busyKey = "__lib_create__"
        errorMessage = nil
        defer { busyKey = nil }
        do {
            _ = try await client.openClawNativeRequest("skills.library.save", params: .object([
                "expectedRevision": .null,
                "slug": .string(slug),
                "content": .string(content),
            ]), timeout: .seconds(25))
            showCreateLibrarySheet = false
            newLibrarySlug = ""
            noticeMessage = String(localized: "Created library skill \"\(slug)\".")
            await loadLibrary()
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func saveLibrarySkill(_ detail: LibraryDetail) async {
        busyKey = detail.skillId
        errorMessage = nil
        defer { busyKey = nil }
        let retained = detail.files.filter(\.isExistingUnchanged).map(\.path)
        let changedFiles: [JSONValue] = detail.files.filter { !$0.isExistingUnchanged }.map { f in
            .object([
                "path": .string(f.path),
                "content": .string(f.content),
                "encoding": .string("utf8"),
                "executable": .bool(f.executable),
            ])
        }
        var params: [String: JSONValue] = [
            "skillId": .string(detail.skillId),
            "expectedRevision": .string(detail.revision),
            "slug": .string(detail.slug),
            "content": .string(detail.content),
        ]
        if !retained.isEmpty { params["retainFiles"] = .array(retained.map(JSONValue.string)) }
        if !changedFiles.isEmpty { params["files"] = .array(changedFiles) }
        do {
            _ = try await client.openClawNativeRequest("skills.library.save", params: .object(params), timeout: .seconds(25))
            editingLibraryDetail = nil
            noticeMessage = String(localized: "Saved library skill \"\(detail.slug)\".")
            await loadLibrary()
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func mutateLibrarySkill(skillId: String, expectedRevision: String, action: String, targetRevision: String? = nil) async {
        busyKey = skillId
        errorMessage = nil
        defer { busyKey = nil }
        var params: [String: JSONValue] = [
            "skillId": .string(skillId),
            "expectedRevision": .string(expectedRevision),
            "action": .string(action),
        ]
        if let targetRevision, !targetRevision.isEmpty {
            params["revision"] = .string(targetRevision)
        }
        do {
            _ = try await client.openClawNativeRequest("skills.library.mutate", params: .object(params), timeout: .seconds(20))
            editingLibraryDetail = nil
            noticeMessage = String(localized: "Completed library action: \(action).")
            await loadLibrary()
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    func toggleSessionPin(row: LibraryRow) async {
        guard !librarySessionKey.isEmpty else { return }
        busyKey = row.id
        errorMessage = nil
        defer { busyKey = nil }
        let isPinned = pinnedLibraryIds.contains(row.id)
        var params: [String: JSONValue] = [
            "sessionKey": .string(librarySessionKey),
            "action": .string(isPinned ? "detach" : "attach"),
            "skillId": .string(row.id),
        ]
        if !isPinned && !row.revision.isEmpty { params["revision"] = .string(row.revision) }
        do {
            _ = try await client.openClawNativeRequest("skills.library.activate", params: .object(params), timeout: .seconds(15))
            noticeMessage = isPinned ? "Detached \(row.slug) from session." : "Attached \(row.slug) to session (next turn)."
            await loadLibrary()
        } catch {
            errorMessage = OpenClawErrors.message(for: error)
        }
    }

    // MARK: Embedded Workshop Actions (Strictly Guards Required `expectedRevisionHash`)

    func proposalAction(_ prop: ProposalRow, method: String, label: String) async {
        guard prop.degradedState == nil else {
            errorMessage = String(localized: "Proposal draft file is missing; inspect in Skill Workshop.")
            return
        }
        guard let hash = prop.revisionHash, !hash.isEmpty else {
            errorMessage = String(localized: "Proposal revision hash is unavailable; pull to refresh.")
            return
        }
        busyKey = prop.id
        errorMessage = nil
        noticeMessage = nil
        defer { busyKey = nil }
        var params: [String: JSONValue] = [
            "proposalId": .string(prop.id),
            "expectedRevisionHash": .string(hash),
        ]
        if !selectedAgentId.isEmpty { params["agentId"] = .string(selectedAgentId) }
        do {
            _ = try await client.openClawNativeRequest(method, params: .object(params), timeout: .seconds(30))
            noticeMessage = "\(label) \"\(prop.title)\"."
            await loadAll()
        } catch {
            if OpenClawWorkshopSupport.isRevisionChanged(error) {
                errorMessage = String(localized: "Proposal changed remotely. Reloading latest proposals…")
                await loadProposals()
            } else {
                errorMessage = OpenClawErrors.message(for: error)
            }
        }
    }

    // MARK: Parsers

    private func parseSkills(_ payload: JSONValue) {
        skills = (payload["skills"]?.array ?? []).compactMap { s in
            guard let name = RosterText.trimmed(s["name"]) ?? RosterText.trimmed(s["skillKey"]) else { return nil }
            let key = RosterText.trimmed(s["skillKey"]) ?? name
            let missing = OpenClawSkillsSupport.parseMissingRequirements(s["missing"])
            let installs: [InstallOption] = (s["install"]?.array ?? []).compactMap { opt in
                guard let id = opt["id"]?.string else { return nil }
                return InstallOption(
                    id: id,
                    kind: opt["kind"]?.string ?? "brew",
                    label: opt["label"]?.string ?? id,
                    bins: (opt["bins"]?.array ?? []).compactMap(\.string)
                )
            }
            let ch = s["clawhub"]
            return SkillItem(
                id: key,
                skillKey: key,
                name: name,
                description: s["description"]?.string ?? "",
                emoji: RosterText.trimmed(s["emoji"]),
                source: s["source"]?.string ?? "openclaw",
                filePath: RosterText.trimmed(s["filePath"]),
                homepage: RosterText.trimmed(s["homepage"]),
                enabled: !(s["disabled"]?.bool ?? false),
                eligible: s["eligible"]?.bool ?? true,
                always: s["always"]?.bool ?? false,
                blockedByAllowlist: s["blockedByAllowlist"]?.bool ?? false,
                blockedByAgentFilter: s["blockedByAgentFilter"]?.bool ?? false,
                platformIncompatible: s["platformIncompatible"]?.bool ?? false,
                primaryEnv: RosterText.trimmed(s["primaryEnv"]),
                missing: missing,
                allInstallOptions: installs,
                clawhubSlug: RosterText.trimmed(ch?["slug"]),
                clawhubVersion: RosterText.trimmed(ch?["installedVersion"]),
                clawhubStatus: RosterText.trimmed(ch?["status"]),
                hasSkillCard: s["skillCard"]?["present"]?.bool ?? false
            )
        }
    }

    private func parseTools(_ payload: JSONValue) {
        let profiles = (payload["profiles"]?.array ?? []).reduce(into: [String: String]()) { labels, profile in
            if let id = RosterText.trimmed(profile["id"]) { labels[id] = RosterText.trimmed(profile["label"]) ?? id }
        }
        toolGroups = (payload["groups"]?.array ?? []).compactMap { g in
            guard let id = g["id"]?.string else { return nil }
            let tools: [ToolItem] = (g["tools"]?.array ?? []).compactMap { t in
                guard let tid = t["id"]?.string else { return nil }
                let params: [ToolParam] = (t["parameters"]?.array ?? []).compactMap { p in
                    guard let pname = p["name"]?.string else { return nil }
                    return ToolParam(
                        name: pname,
                        type: RosterText.trimmed(p["type"]),
                        required: p["required"]?.bool ?? false,
                        description: RosterText.trimmed(p["description"])
                    )
                }
                return ToolItem(
                    id: tid,
                    label: t["label"]?.string ?? tid,
                    description: t["description"]?.string ?? "",
                    fullDescription: RosterText.trimmed(t["fullDescription"]) ?? RosterText.trimmed(t["rawDescription"]),
                    risk: RosterText.trimmed(t["risk"]),
                    optional: t["optional"]?.bool ?? false,
                    tags: (t["tags"]?.array ?? []).compactMap(\.string),
                    deniedBySession: t["deniedBySession"]?.bool ?? false,
                    parameters: params,
                    defaultProfiles: (t["defaultProfiles"]?.array ?? []).compactMap { value in
                        RosterText.trimmed(value).map { profiles[$0] ?? $0 }
                    }
                )
            }
            return ToolGroup(
                id: id,
                label: g["label"]?.string ?? id.capitalized,
                source: g["source"]?.string ?? "core",
                pluginId: RosterText.trimmed(g["pluginId"]),
                tools: tools
            )
        }
    }
}


// MARK: - Hub tabs (Plugins · Skills · Skill workshop)

/// The three pages the web groups under one hub. A tap swaps the page shown for that tab's page.
enum OCSkillsHubTab: String, CaseIterable, Hashable {
    case plugins = "openclaw-plugins"
    case skills = "openclaw-skills"
    case workshop = "openclaw-skill-workshop"

    var title: String {
        switch self {
        case .plugins: OpenClawPageTitle.plugins
        case .skills: OpenClawPageTitle.skills
        case .workshop: OpenClawPageTitle.skillWorkshop
        }
    }
}

@MainActor
enum OCSkillsHub {
    static let skillsDocs = "https://docs.openclaw.ai/tools/skills"
    static let workshopDocs = "https://docs.openclaw.ai/tools/skill-workshop"

    /// Puts the tab's page where `page` is in its navigation stack (so Back still leaves the hub in one step).
    static func open(_ tab: OCSkillsHubTab, from page: UIViewController?, client: any GatewayClient, account: GatewayAccount,
                     agentId: String? = nil) {
        guard let page, let nav = page.navigationController else { return }
        // A pinned hub destination must remain the root of its own tab. Returning to it
        // restores the original filters, scroll position, and tab title.
        let root = nav.viewControllers.first
        let pinnedTab = OCSkillsHubTab.allCases.first { nav.tabBarItem.tag == TabChoice.page($0.rawValue).tag }
        if pinnedTab == tab {
            nav.popToRootViewController(animated: false)
            return
        }
        let next: UIViewController = switch tab {
        case .plugins: OpenClawPluginsScreen.make(client: client, account: account, hubAgentId: agentId)
        case .skills: OpenClawSkillsScreen.make(client: client, account: account, agentId: agentId)
        case .workshop: OpenClawSkillWorkshopScreen.make(client: client, account: account, bots: M2Wiring.model?.bots ?? [], agentId: agentId)
        }
        next.navigationItem.largeTitleDisplayMode = .never
        var stack = nav.viewControllers
        if pinnedTab != nil && page === root {
            nav.pushViewController(next, animated: false)
        } else if let index = stack.firstIndex(where: { $0 === page }) {
            stack.removeSubrange(index...)
            stack.append(next)
            nav.setViewControllers(stack, animated: false)
        } else {
            nav.pushViewController(next, animated: true)
        }
    }
}

struct OCSkillsHubTabs: View {
    var current: OCSkillsHubTab
    var open: (OCSkillsHubTab) -> Void

    var body: some View {
        OCTabs(OCSkillsHubTab.allCases,
               selection: Binding(get: { current }, set: { tab in if tab != current { open(tab) } }),
               identifier: "openclaw.hub.tabs") { $0.title }
    }
}

// MARK: - Small pieces the Skills pages share

/// The same controls stay in reach above both directories on a compact phone.
struct OCHubSegments<Choice: Hashable>: View {
    let installedCount: Int?
    let installed: Choice
    let discovery: Choice
    let title: String
    let identifier: String
    @Binding var selection: Choice

    var body: some View {
        let label = installedCount.map { String(localized: "Installed \($0)") } ?? String(localized: "Installed")
        OCSeg(String(localized: "Show"), options: [(title: label, value: installed), (title: title, value: discovery)],
              selection: $selection, fills: true)
            .accessibilityIdentifier(identifier)
            .padding(.horizontal, OCLook.gutter(false))
            .padding(.vertical, dp(10))
            .background(OCColor.page)
    }
}

/// A small mark in a card's corner (DENIED, HIGH, opt).
struct OCSkillsMark: View {
    var text: String
    var tone: OCTone = .neutral

    var body: some View {
        Text(text)
            .font(Font.inkBotSystem(.caption2, design: .monospaced))
            .foregroundStyle(tone == .neutral ? Color.inkBotLabel2 : tone.color)
            .padding(.horizontal, dp(6))
            .padding(.vertical, dp(1))
            .background(tone == .neutral ? OCColor.inset : tone.color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: dp(4), style: .continuous))
    }
}

/// A line that is waiting on the gateway.
struct OCSkillsLoading: View {
    var text: String

    var body: some View {
        HStack(spacing: dp(10)) {
            ProgressView()
            Text(text).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, dp(24))
    }
}

/// An amber or red line inside a card of rows.
struct OCSkillsWarnLine: View {
    var text: String
    var systemImage = "exclamationmark.triangle"
    var tone: OCTone = .warn

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(Font.inkBot(.footnote))
        .foregroundStyle(tone.color)
        .padding(.horizontal, dp(16))
        .padding(.vertical, dp(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The page's saved and error lines (also at the top of its sheets, where the page behind is hidden).
struct OCSkillsNotices: View {
    var model: OpenClawSkillsModel

    var body: some View {
        if let notice = model.noticeMessage { OCNotice(notice, tone: .ok) }
        if let error = model.errorMessage { OCNotice(error, tone: .bad) }
    }
}

/// A text editor in a field's box, in the code face.
struct OCSkillsEditor: View {
    @Binding var text: String
    var minHeight: CGFloat = 180
    var label: String

    var body: some View {
        TextEditor(text: $text)
            .font(OCLook.mono)
            .foregroundStyle(Color.inkBotLabel)
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, dp(8))
            .padding(.vertical, dp(4))
            .frame(minHeight: dp(minHeight))
            .ocFieldBack()
            .accessibilityLabel(label)
    }
}

/// A filter chip of the hub pages (Skills: All, Ready…; Plugins: All, Featured…): one chosen style per look, so the
/// chip row reads the same from one hub tab to the next. Chosen: a lighter box with the accent's edge in the look,
/// a soft accent capsule with it off. Not chosen: an outline in the look, a grey capsule with it off.
struct OCHubFilterChip: View {
    var title: String
    var systemImage: String?
    var count: Int?
    var chosen: Bool
    var action: () -> Void

    var body: some View {
        let look = OCLook.on
        let shape = look ? AnyShape(RoundedRectangle(cornerRadius: OCLook.radius(.small), style: .continuous)) : AnyShape(Capsule())
        Button {
            Haptics.play(.selection)
            action()
        } label: {
            HStack(spacing: dp(4)) {
                if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
                Text(title).lineLimit(1)
                if let count {
                    Text(count.formatted()).monospacedDigit().foregroundStyle(countInk(look))
                }
            }
            .font(Font.inkBot(.caption, weight: chosen ? .semibold : .regular))
            .foregroundStyle(ink(look))
            .padding(.horizontal, dp(10))
            .frame(minHeight: dp(DeviceWord.isMac ? 24 : 30))
            .background(fill(look), in: shape)
            .overlay { if look { shape.stroke(chosen ? OCColor.accent : OCColor.edge, lineWidth: InkBotShape.hairline) } }
            // The chip keeps its drawn height; a finger gets the full 44 points.
            .frame(minHeight: DeviceWord.isMac ? nil : dp(44))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func ink(_ look: Bool) -> Color {
        if look { return chosen ? Color.inkBotLabel : Color.inkBotLabel2 }
        return chosen ? OCColor.accentText : Color.inkBotLabel
    }

    private func countInk(_ look: Bool) -> Color {
        let quieter = InkBotAlpha.secondary
        if chosen { return look ? Color.inkBotLabel2 : OCColor.accentText.opacity(quieter) }
        return look ? Color.inkBotLabel3 : Color.inkBotLabel2
    }

    private func fill(_ look: Bool) -> Color {
        if look { return chosen ? OCColor.inset : Color.clear }
        return chosen ? OCColor.accent.opacity(0.18) : OCColor.inset
    }
}

// MARK: - Page

struct OpenClawSkillsView: View {
    @Bindable var model: OpenClawSkillsModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var wide: Bool { sizeClass == .regular }
    private var hasClawHubSkills: Bool { model.skills.contains(where: { $0.clawhubSlug != nil }) }
    private var canUpdateAll: Bool { model.canManageInstalled && hasClawHubSkills }
    private var searching: Bool { !model.hubQuery.isEmpty && (model.tab == .installed || model.tab == .discover) }
    @State private var previousSkillsTab: OpenClawSkillsModel.Tab = .installed

    var body: some View {
        OCPage {
            if wide || DeviceWord.isMac {
                OCPageHead(subtitle: String(localized: "Manage your agent’s skills and tools."),
                           learnMore: URL(string: OCSkillsHub.skillsDocs),
                           openHelp: { model.openExternalURL(OCSkillsHub.skillsDocs) }) {
                    if wide { wideHeadActions }
                }
                OCSkillsHubTabs(current: .skills) { model.openHub?($0) }
            }
            controls
            OCSkillsNotices(model: model)
            sectionBody
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !wide && !DeviceWord.isMac && !searching && (model.tab == .installed || model.tab == .discover) {
                OCHubSegments(installedCount: model.inventoryVerified || !model.skills.isEmpty ? model.skills.count : nil,
                              installed: .installed, discovery: .discover, title: String(localized: "Discover Skills"),
                              identifier: "openclaw.skills.tabs", selection: $model.tab)
            }
        }
        .refreshable {
            if model.tab == .discover || searching {
                async let catalog: Void = model.searchHub()
                await model.loadAll()
                await catalog
            } else {
                await model.loadAll()
            }
        }
        // Fetch featured skills while installed skills are visible. A tab switch needs no new request.
        .task(id: model.hubQuery) {
            if !model.hubQuery.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled, model.displayedHubQuery != model.hubQuery else { return }
            await model.searchHub()
        }
        .onOpenClawEvents(client: model.client, matching: ["skills.changed"]) { _ in
            await model.loadAll()
        }
        .onChange(of: model.selectedAgentId) { _, _ in Task { await model.loadAll() } }
        #if DEBUG
        .task {
            if let section = OpenClawPageDebugHook.wantedTab(among: OpenClawSkillsModel.Tab.allCases,
                                                             bar: "openclaw.skills.sections", title: { String(localized: LocalizedStringResource(stringLiteral: $0.rawValue)) }) {
                model.tab = section
            }
        }
        #endif
        .toolbar {
            if !wide {
                ToolbarItem(placement: .primaryAction) { moreMenu.ocBarGlyph() }
                    .ocBarItem()
            }
        }
        .sheet(item: $model.detailSkill, onDismiss: { model.skillSheetDismissed() }) { skill in
            OpenClawSkillDetailSheet(model: model, skill: skill)
        }
        .sheet(item: $model.detailClawHub) { hub in
            OpenClawClawHubDetailSheet(model: model, item: hub)
        }
        .sheet(item: wide ? .constant(nil) : $model.editingLibraryDetail) { detail in
            OpenClawLibraryEditorSheet(model: model, detail: detail)
        }
        .sheet(isPresented: $model.showCreateLibrarySheet) {
            OCSkillsNewLibrarySheet(model: model)
        }
    }

    // MARK: Head

    private var agentTitle: String { model.selectedAgentId.isEmpty ? String(localized: "Default agent") : model.selectedAgentId }

    @ViewBuilder private var agentPicker: some View {
        Picker("Agent", selection: $model.selectedAgentId) {
            Text("Default agent").tag("")
            ForEach(model.availableAgentIds, id: \.self) { id in
                Text(id).tag(id)
            }
        }
        .disabled(model.busyKey != nil)
    }

    @ViewBuilder private var wideHeadActions: some View {
        if model.availableAgentIds.count > 1 {
            Menu { agentPicker } label: {
                OCMenuLabel(text: String(localized: "Agent: \(agentTitle)"), systemImage: "person.crop.square")
            }
            .accessibilityIdentifier("openclaw.skills.agent")
        }
        if model.tab == .library {
            if model.canWrite {
                Button { model.showCreateLibrarySheet = true } label: { Label("New Library Skill", systemImage: "plus") }
                    .ocButton(.primary)
                    .disabled(model.busyKey != nil)
            }
        } else if model.tab == .installed, canUpdateAll {
            Button { Task { await model.updateClawHubSkills(all: true) } } label: {
                Label(model.busyKey == "__update_all__" ? String(localized: "Updating ClawHub Skills…") : String(localized: "Update All ClawHub Skills"),
                      systemImage: "arrow.triangle.2.circlepath")
            }
            .ocButton()
            .disabled(model.busyKey != nil)
        }
    }

    private var moreMenu: some View {
        Menu {
            if model.availableAgentIds.count > 1 { agentPicker }
            Section {
                Button { model.openHub?(.plugins) } label: { Label(OpenClawPageTitle.plugins, systemImage: "puzzlepiece.extension") }
                Button { model.openHub?(.workshop) } label: { Label(OpenClawPageTitle.skillWorkshop, systemImage: "hammer") }
            }
            if canUpdateAll {
                Button { Task { await model.updateClawHubSkills(all: true) } } label: {
                    Label("Update All ClawHub Skills", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(model.busyKey != nil)
            }
            if model.canWrite {
                Button { model.showCreateLibrarySheet = true } label: { Label("New Library Skill", systemImage: "plus") }
                    .disabled(model.busyKey != nil)
            }
            Button { model.openExternalURL(OCSkillsHub.skillsDocs) } label: { Label("Learn more", systemImage: "book") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("openclaw.skills.more")
    }

    // MARK: Section pills, search, filter chips

    private var skillSearch: some View {
        HStack(spacing: dp(8)) {
            OCSearchField(String(localized: "Search skills and ClawHub"), text: $model.searchQuery)
                .submitLabel(.search)
                .accessibilityIdentifier("openclaw.skills.search")
            Button {
                previousSkillsTab = model.tab
                model.tab = .library
            } label: { Label("Skill Library", systemImage: "books.vertical") }
            .labelStyle(.iconOnly)
            .ocButton(.secondary, iconOnly: true)
            .accessibilityIdentifier("openclaw.skills.library")
            Button {
                previousSkillsTab = model.tab
                model.tab = .tools
            } label: { Label("Tools", systemImage: "wrench.and.screwdriver") }
            .labelStyle(.iconOnly)
            .ocButton(.secondary, iconOnly: true)
            .accessibilityIdentifier("openclaw.skills.tools")
        }
    }

    private var sectionPills: some View {
        OCSeg(String(localized: "Show"), options: [
            (title: String(localized: "Installed"), value: .installed),
            (title: String(localized: "Discover Skills"), value: .discover)
        ], selection: $model.tab, fills: !wide)
        .accessibilityIdentifier("openclaw.skills.tabs")
    }

    private var filterChips: some View {
        HStack(spacing: dp(6)) {
            ForEach(OpenClawSkillsModel.InstalledFilter.allCases) { filter in
                OCHubFilterChip(title: String(localized: LocalizedStringResource(stringLiteral: filter.rawValue)),
                                count: model.count(filter), chosen: model.installedFilter == filter) {
                    model.installedFilter = filter
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        switch model.tab {
        case .installed, .discover:
            skillSearch
            if !searching {
                if wide || DeviceWord.isMac { sectionPills }
                if model.tab == .installed && !model.skills.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) { filterChips.padding(.horizontal, dp(1)) }
                }
            }
        case .library, .tools:
            HStack(spacing: dp(8)) {
                Button { model.tab = previousSkillsTab } label: {
                    Label("Skills", systemImage: "chevron.backward")
                }
                .ocButton(.ghost)
                .accessibilityIdentifier("openclaw.skills.return")
                Text(model.tab == .library ? String(localized: "Skill Library") : String(localized: "Tools"))
                    .font(Font.inkBot(.headline))
                    .accessibilityAddTraits(.isHeader)
            }
            if model.tab == .library {
                OCSearchField(String(localized: "Search library"), text: $model.librarySearch)
                if wide { OCHint(String(localized: "\(model.libraryEntries.count) in the Skill Library")) }
            } else {
                OCSearchField(String(localized: "Search tools and groups"), text: $model.toolSearch)
                if wide, model.toolsError == nil && !model.toolsLoading && !model.loading {
                    let tools = model.toolGroups.reduce(0) { $0 + $1.tools.count }
                    OCHint(String(localized: "\(tools) tools in \(model.toolGroups.count) groups"))
                }
            }
        }
    }

    @ViewBuilder private var sectionBody: some View {
        if model.tab == .installed || searching {
            if let error = model.inventoryError {
                OCNotice(error, tone: .warn) {
                    Button("Try Again") { Task { await model.loadAll() } }.ocButton()
                }
            } else if model.inventoryLoading && !model.inventoryVerified && !model.skills.isEmpty {
                OCHint(String(localized: "Refreshing…"))
            }
        }
        if searching {
            if !model.filteredSkills.isEmpty || (model.skills.isEmpty && model.inventoryLoading) {
                OCSection(String(localized: "Installed")) { OCSkillsInstalledSection(model: model, wide: wide) }
            }
            OCSkillsHubSection(model: model)
        } else {
            switch model.tab {
            case .installed: OCSkillsInstalledSection(model: model, wide: wide)
            case .discover: OCSkillsHubSection(model: model)
            case .library: OCSkillsLibrarySection(model: model, wide: wide)
            case .tools: OCSkillsToolsSection(model: model, wide: wide)
            }
        }
    }
}

// MARK: - Installed

private struct OCSkillsInstalledSection: View {
    var model: OpenClawSkillsModel
    var wide: Bool

    var body: some View {
        let shown = model.filteredSkills
        VStack(alignment: .leading, spacing: dp(12)) {
            if model.inventoryLoading && model.skills.isEmpty {
                OCSkillsLoading(text: String(localized: "Loading skills…"))
            } else if model.skills.isEmpty {
                if model.inventoryError == nil {
                    OCEmpty(String(localized: "No installed skills"), message: String(localized: "Browse ClawHub to find skills for this agent."), systemImage: "square.grid.2x2") {
                        Button("Browse ClawHub") { model.tab = .discover }.ocButton(.primary)
                    }
                }
            } else if shown.isEmpty {
                OCEmpty(String(localized: "No matching skills"), systemImage: "magnifyingglass") {
                    Button("Clear Filters") {
                        model.searchQuery = ""
                        model.installedFilter = .all
                    }.ocButton()
                }
            } else {
                if wide {
                    OCGrid(minimum: 220) {
                        ForEach(shown) { skill in OCSkillsInstalledCard(model: model, skill: skill, wide: true) }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { skill in
                            if skill.id != shown.first?.id { OCDivider().padding(.leading, dp(68)) }
                            OCSkillsInstalledCard(model: model, skill: skill, wide: false)
                        }
                    }
                    .ocCardBack()
                }
            }
            // The Curator's figures sit under the cards, out of the way of the list.
            if model.hubQuery.isEmpty, let curator = model.curatorCountsSummary {
                OCHint(curator).padding(.horizontal, dp(OCLook.on ? 2 : 16))
            }
        }
    }
}

extension OpenClawSkillsModel.SkillItem {
    /// Keep user-defined names intact. The detail view also includes the exact installation key.
    var displayTitle: String {
        switch name {
        case "git-helper": return String(localized: "Git Helper")
        case "weather": return String(localized: "Weather")
        case "release-notes": return String(localized: "Release Notes")
        case "meeting-minutes": return String(localized: "Meeting Minutes")
        case "trip-planner": return String(localized: "Trip Planner")
        case "image-resize": return String(localized: "Resize Images")
        case "spreadsheet": return String(localized: "Spreadsheet")
        default:
            if name == name.lowercased() && name.contains("-") { return SkillPresentation.title(name) }
            return name
        }
    }

    var purpose: String { SkillPresentation.purpose(name, description: description) }

    /// Examples are authored locally. A remote package cannot supply text to a new chat.
    var example: String? {
        switch name.lowercased() {
        case "git-helper": String(localized: "Summarize the changes on this branch and suggest a commit message.")
        case "weather": String(localized: "Will I need an umbrella tomorrow? Ask me which city first.")
        case "meeting-minutes": String(localized: "Turn these meeting notes into a checklist with owners.")
        case "release-notes": String(localized: "Write release notes from the changes merged this week.")
        case "trip-planner": String(localized: "Help me plan a weekend trip. Ask about my budget and interests first.")
        case "image-resize": String(localized: "Resize this image to 1200 pixels wide and keep its proportions.")
        case "spreadsheet": SkillPresentation.example("xlsx")
        default: SkillPresentation.example(name)
        }
    }

    /// On and ready: the green dot.
    var isReady: Bool { enabled && eligible }

    /// Why the dot is grey, in two words.
    var missingWord: String? {
        if !missing.bins.isEmpty || !missing.anyBins.isEmpty { return String(localized: "Missing bin") }
        if !missing.env.isEmpty { return String(localized: "Missing key") }
        if !missing.config.isEmpty { return String(localized: "Missing config") }
        if !missing.os.isEmpty { return String(localized: "Other system") }
        if blockedByAllowlist || blockedByAgentFilter { return String(localized: "Blocked") }
        return nil
    }

    var stateWord: String {
        if !enabled { return String(localized: "Disabled") }
        return eligible ? String(localized: "Ready") : String(localized: "Needs setup")
    }

    var sourceTitle: String {
        switch source {
        case "openclaw-bundled": String(localized: "Bundled with OpenClaw")
        case "openclaw-managed": String(localized: "Managed by OpenClaw")
        case "openclaw-workspace": String(localized: "Agent workspace")
        case "openclaw-extra": String(localized: "Additional skills")
        default: source
        }
    }
}

private struct OCSkillsInstalledCard: View {
    var model: OpenClawSkillsModel
    var skill: OpenClawSkillsModel.SkillItem
    var wide: Bool

    var body: some View {
        Button { model.openSkillDetail(skill) } label: {
            HStack(spacing: dp(12)) {
                SkillIcon(name: skill.name, category: nil, size: 42)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(skill.displayTitle)
                        .font(Font.inkBot(.body, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(2)
                    Text(skill.purpose.isEmpty ? skill.sourceTitle : skill.purpose)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(2)
                    HStack(spacing: dp(6)) {
                        OCDot(skill.isReady ? .ok : (skill.enabled ? .warn : .neutral))
                        Text((skill.enabled && !skill.eligible ? skill.missingWord : nil) ?? skill.stateWord)
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3)
            }
            .padding(dp(14))
            .contentShape(Rectangle())
        }
        .ocPress()
        .background {
            if wide { Color.clear.ocCardBack() }
        }
        .contextMenu { menu }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(skill.displayTitle), \(skill.stateWord)")
        .accessibilityHint(skill.purpose)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("openclaw.skills.card.\(skill.skillKey)")
    }

    @ViewBuilder private var menu: some View {
        if model.canManageInstalled {
            Button {
                Task { await model.toggle(skill, enabled: !skill.enabled) }
            } label: {
                Label(skill.enabled ? String(localized: "Disable") : String(localized: "Enable"), systemImage: skill.enabled ? "pause.circle" : "play.circle")
            }
            .disabled(model.busyKey != nil)
            ForEach(skill.matchingInstallOptions) { option in
                Button { Task { await model.runLocalInstall(skill: skill, option: option) } } label: {
                    Label(option.label, systemImage: "arrow.down.circle")
                }
                .disabled(model.busyKey != nil)
            }
        }
        Button { model.openSkillDetail(skill) } label: { Label("Details", systemImage: "info.circle") }
    }
}

// MARK: - ClawHub

private struct OCSkillsHubSection: View {
    var model: OpenClawSkillsModel

    var body: some View {
        OCSection(String(localized: "ClawHub Skills")) {
            if model.displayedHubQuery != model.hubQuery || (model.searchingHub && model.hubResults.isEmpty) {
                OCSkillsLoading(text: String(localized: "Searching ClawHub…"))
            } else {
                if let error = model.hubError {
                    OCNotice(error, tone: .warn) {
                        Button("Try Again") { Task { await model.searchHub() } }.ocButton()
                    }
                }
                if !model.hubResults.isEmpty {
                    OCGrid(minimum: 260) {
                        ForEach(model.hubResults) { item in
                            OCSkillsHubCard(model: model, item: item)
                        }
                    }
                } else if model.hubError == nil {
                    if model.hubQuery.isEmpty {
                        OCEmpty(String(localized: "No featured skills"), message: String(localized: "Search ClawHub by name or keyword."), systemImage: "magnifyingglass")
                    } else {
                        OCEmpty(String(localized: "No matching skills"), systemImage: "magnifyingglass") {
                            Button("Clear Search") { model.searchQuery = "" }.ocButton()
                        }
                    }
                }
            }
        }
    }
}

private struct OCSkillsHubCard: View {
    var model: OpenClawSkillsModel
    var item: OpenClawSkillsSupport.HubItem

    private var source: String {
        [item.ownerHandle.map { "@\($0)" }, item.version.map { "v\($0)" }, item.installRef].compactMap { $0 }.joined(separator: " · ")
    }

    private func inspect() {
        guard model.busyKey == nil else { return }
        model.errorMessage = nil
        model.noticeMessage = nil
        model.detailClawHub = item
    }

    var body: some View {
        // Review the specific publisher and release before installation, including external items.
        Button(action: inspect) {
            VStack(alignment: .leading, spacing: dp(10)) {
                HStack(spacing: dp(12)) {
                    SkillIcon(name: item.slug, category: nil, size: 42)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(item.displayName)
                            .font(Font.inkBot(.body, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                            .lineLimit(2)
                        Text(source)
                            .font(Font.inkBot(.caption))
                            .foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward")
                        .font(Font.inkBot(.footnote, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel3)
                }
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(Font.inkBot(.footnote))
                        .foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(3)
                }
                if item.trustState == "not-scanned-by-clawhub" {
                    Label("Not scanned by ClawHub — review carefully before installing.", systemImage: "exclamationmark.shield")
                        .font(Font.inkBot(.caption))
                        .foregroundStyle(Color.inkBotOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(dp(14))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .ocCardBack()
            .contentShape(Rectangle())
        }
        .ocPress()
        .disabled(model.busyKey != nil)
        .accessibilityHint("Review skill details and installation options")
        .accessibilityIdentifier("openclaw.skills.hub.\(item.installRef)")
    }
}

// MARK: - Library

private struct OCSkillsLibrarySection: View {
    @Bindable var model: OpenClawSkillsModel
    var wide: Bool

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: dp(16)) {
                listColumn.frame(width: dp(300))
                editorColumn
            }
        } else {
            listColumn
        }
    }

    private var sessionTitle: String {
        model.effectiveSessionChoices.first(where: { $0.key == model.librarySessionKey })?.label ?? "None"
    }

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            OCSeg(String(localized: "Scope"), options: [(title: String(localized: "All"), value: "all"), (title: String(localized: "Mine"), value: "mine"), (title: String(localized: "Team"), value: "team")],
                  selection: $model.libraryScope)
                .onChange(of: model.libraryScope) { _, _ in Task { await model.loadLibrary() } }
            if let error = model.sessionListError {
                OCNotice(error, tone: .warn) {
                    Button("Retry") { Task { await model.loadTools(refreshSessions: true) } }.ocButton()
                }
            }
            if !model.effectiveSessionChoices.isEmpty {
                Menu {
                    Picker("Pin for session", selection: $model.librarySessionKey) {
                        Text("None").tag("")
                        ForEach(model.effectiveSessionChoices, id: \.key) { session in
                            Text(session.label).tag(session.key)
                        }
                    }
                } label: {
                    OCMenuLabel(text: String(localized: "Pin for session: \(sessionTitle)"))
                }
                .onChange(of: model.librarySessionKey) { _, _ in Task { await model.loadLibrary() } }
                .accessibilityIdentifier("openclaw.skills.library.session")
            }
            if let note = model.libraryDefaultNotice { OCHint(note) }
            if !wide, model.canWrite {
                Button { model.showCreateLibrarySheet = true } label: { Label("New Library Skill", systemImage: "plus") }
                    .ocButton(.secondary, fullWidth: true)
                    .disabled(model.busyKey != nil)
            }
            let shown = model.visibleLibraryEntries
            if let error = model.libraryError {
                OCNotice(error, tone: .warn) {
                    Button("Try Again") { Task { await model.loadLibrary() } }.ocButton()
                }
            } else if model.libraryEntries.isEmpty && model.loading {
                OCSkillsLoading(text: String(localized: "Loading library…"))
            } else if model.libraryEntries.isEmpty {
                OCEmpty(String(localized: "Nothing in the library"), message: String(localized: "No personal or team skills saved in the Skill Library yet."),
                        systemImage: "books.vertical")
            } else if shown.isEmpty {
                OCEmpty(String(localized: "No matching library skills"), systemImage: "magnifyingglass") {
                    Button("Clear Search") { model.librarySearch = "" }.ocButton()
                }
            } else {
                ForEach(shown) { entry in
                    OCSkillsLibraryCard(model: model, entry: entry, chosen: wide && model.editingLibraryDetail?.skillId == entry.id)
                }
            }
        }
    }

    @ViewBuilder private var editorColumn: some View {
        if let detail = model.editingLibraryDetail {
            OpenClawLibraryEditorContent(model: model, detail: detail, inSheet: false)
                .id("\(detail.skillId)@\(detail.revision)")
                .padding(dp(16))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .ocCardBack()
        } else {
            OCEmpty(String(localized: "Pick a skill"), message: String(localized: "Choose a library skill to read or edit it."), systemImage: "book")
                .ocCardBack()
        }
    }
}

private struct OCSkillsLibraryCard: View {
    var model: OpenClawSkillsModel
    var entry: OpenClawSkillsModel.LibraryRow
    var chosen: Bool

    private var source: String {
        [entry.shared ? String(localized: "Team") : String(localized: "Personal"),
         entry.ownerLabel.isEmpty ? nil : entry.ownerLabel,
         entry.revision.isEmpty ? nil : "rev \(entry.revision.prefix(8))",
         entry.enabled ? nil : String(localized: "Disabled")].compactMap { $0 }.joined(separator: " · ")
    }

    private func open() {
        guard model.busyKey == nil else { return }
        Task { await model.openLibraryEntry(entry) }
    }

    var body: some View {
        let pinned = model.pinnedLibraryIds.contains(entry.id)
        let canPin = !model.librarySessionKey.isEmpty && model.canWrite
        VStack(alignment: .leading, spacing: dp(8)) {
            HStack(alignment: .center, spacing: dp(10)) {
                SkillIcon(name: entry.slug, category: nil, size: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(1)) {
                    Text(entry.slug)
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel)
                        .lineLimit(1)
                    Text(source).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
                }
                Spacer(minLength: 0)
                if canPin {
                    Button(pinned ? String(localized: "Pinned") : String(localized: "Pin")) { Task { await model.toggleSessionPin(row: entry) } }
                        .ocButton(pinned ? OCButtonKind.outline : OCButtonKind.secondary, iconOnly: false)
                        .disabled(model.busyKey != nil)
                }
                Button(entry.canEdit ? String(localized: "Edit") : String(localized: "Open")) { open() }
                    .ocButton(.ghost)
                    .disabled(model.busyKey != nil)
            }
            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(dp(12))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .ocCardBack()
        .overlay {
            if chosen {
                RoundedRectangle(cornerRadius: OCLook.radius(.card), style: .continuous)
                    .strokeBorder(OCColor.accent, lineWidth: dp(1))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .contextMenu {
            Button { open() } label: { Label(entry.canEdit ? String(localized: "Edit") : String(localized: "Open"), systemImage: "square.and.pencil") }
            if canPin {
                Button { Task { await model.toggleSessionPin(row: entry) } } label: {
                    Label(pinned ? String(localized: "Unpin from session") : String(localized: "Pin for session"), systemImage: pinned ? "pin.slash" : "pin")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openclaw.skills.library.\(entry.slug)")
    }
}

/// New Library Skill: a slug and the first SKILL.md.
private struct OCSkillsNewLibrarySheet: View {
    @Bindable var model: OpenClawSkillsModel

    private var slugValid: Bool {
        OpenClawSkillsSupport.isValidLibrarySlug(model.newLibrarySlug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    var body: some View {
        NavigationStack {
            OCPage {
                OCSkillsNotices(model: model)
                OCSection(String(localized: "New library skill")) {
                    OCCard {
                        OCFieldGroup(String(localized: "Slug"), hint: String(localized: "Small letters, numbers and dashes, for example code-review.")) {
                            TextField("code-review", text: $model.newLibrarySlug)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .ocField(mono: true)
                        }
                    }
                }
                OCSection(String(localized: "SKILL.md content")) {
                    OCSkillsEditor(text: $model.newLibraryContent, minHeight: 220, label: String(localized: "SKILL.md content"))
                }
            }
            .navigationTitle("New Library Skill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.showCreateLibrarySheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await model.createLibrarySkill() } }
                        .disabled(model.busyKey != nil || !slugValid)
                }
            }
        }
    }
}

// MARK: - Tools

private struct OCSkillsToolsSection: View {
    @Bindable var model: OpenClawSkillsModel
    var wide: Bool
    @State private var open: Set<String> = []

    private var sessionTitle: String {
        model.effectiveSessionChoices.first(where: { $0.key == model.selectedEffectiveSessionKey })?.label ?? "All catalog tools"
    }

    var body: some View {
        let groups = model.visibleToolGroups
        VStack(alignment: .leading, spacing: dp(14)) {
            top
            if let error = model.toolsError {
                OCNotice(error, tone: .bad) {
                    Button("Retry") { Task { await model.loadTools() } }.ocButton()
                }
            } else if model.toolsLoading || (model.toolGroups.isEmpty && model.loading) {
                OCSkillsLoading(text: String(localized: "Loading tools…"))
            } else if model.toolGroups.isEmpty {
                OCEmpty(String(localized: "No tools"), message: model.selectedEffectiveSessionKey.isEmpty
                        ? "This agent’s catalog is empty." : "No tools are available in this session.", systemImage: "wrench.and.screwdriver")
            } else if groups.isEmpty {
                OCEmpty(String(localized: "No matching tools"), systemImage: "magnifyingglass") {
                    Button("Clear Search") { model.toolSearch = "" }.ocButton()
                }
            } else {
                ForEach(groups) { group in
                    OCSection(group.label, count: group.tools.count) {
                        OCGrid(minimum: 240) {
                            ForEach(group.tools) { tool in
                                let key = "\(group.id)/\(tool.id)"
                                OCSkillsToolCard(tool: tool, isOpen: open.contains(key)) { toggle(key) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func toggle(_ key: String) {
        var next = open
        if next.contains(key) { next.remove(key) } else { next.insert(key) }
        if InkBotMotion.reduced { open = next } else { withAnimation(.easeOut(duration: InkBotMotion.fade)) { open = next } }
    }

    @ViewBuilder private var top: some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            if let error = model.sessionListError {
                OCNotice(error, tone: .warn) {
                    Button("Retry") { Task { await model.loadTools(refreshSessions: true) } }.ocButton()
                }
            }
            if !model.effectiveSessionChoices.isEmpty {
                Menu {
                    Picker("Effective session", selection: $model.selectedEffectiveSessionKey) {
                        Text("All catalog tools").tag("")
                        ForEach(model.effectiveSessionChoices, id: \.key) { session in
                            Text(session.label).tag(session.key)
                        }
                    }
                } label: {
                    OCMenuLabel(text: sessionTitle)
                }
                .onChange(of: model.selectedEffectiveSessionKey) { _, _ in Task { await model.loadTools() } }
                .accessibilityIdentifier("openclaw.skills.tools.session")
            }
            if !model.toolProfiles.isEmpty {
                let title = model.selectedEffectiveSessionKey.isEmpty ? "Catalog profiles" : "Session profile"
                OCHint("\(title) · \(model.toolProfiles.joined(separator: ", "))")
            }
            ForEach(model.effectiveToolNotices, id: \.self) { note in
                OCNotice(note, tone: .warn)
            }
        }
    }
}

private struct OCSkillsToolCard: View {
    var tool: OpenClawSkillsModel.ToolItem
    var isOpen: Bool
    var toggle: () -> Void

    private var riskTone: OCTone {
        switch tool.risk?.lowercased() {
        case "high": .bad
        case "medium": .warn
        default: .neutral
        }
    }

    var body: some View {
        Group {
            if tool.hasDetails {
                Button(action: toggle) { card }
                    .ocPress()
                    .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            } else {
                card.accessibilityElement(children: .combine)
            }
        }
        .accessibilityIdentifier("openclaw.skills.tool.\(tool.id)")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                Text(tool.label)
                    .font(Font.inkBot(.subheadline, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if tool.deniedBySession { OCSkillsMark(text: "DENIED", tone: .bad) }
                if let risk = tool.risk { OCSkillsMark(text: risk.uppercased(), tone: riskTone) }
                if tool.optional { OCSkillsMark(text: String(localized: "opt")) }
                if tool.hasDetails {
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel3).accessibilityHidden(true)
                }
            }
            if !tool.description.isEmpty {
                Text(tool.description)
                    .font(Font.inkBot(.footnote))
                    .foregroundStyle(Color.inkBotLabel2)
                    .lineLimit(isOpen || !tool.hasDetails ? nil : 2)
                    .multilineTextAlignment(.leading)
            }
            if !tool.summary.isEmpty {
                Text(tool.summary).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                    .multilineTextAlignment(.leading)
            }
            if isOpen && tool.hasDetails { more }
        }
        .padding(dp(12))
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .ocCardBack(.control)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var more: some View {
        if let full = tool.fullDescription, full != tool.description {
            Text(full)
                .font(Font.inkBot(.caption))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(tool.parameters) { param in
            Text("• \(param.name)\(param.required ? "*" : "")\(param.type.map { " (\($0))" } ?? "")\(param.description.map { ": \($0)" } ?? "")")
                .font(Font.inkBotSystem(.caption2, design: .monospaced))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
