// The 3x additions to the Capabilities model (docs/spec/3x-capabilities.md §3–§5, §9): Disable Unused, the Tools tab,
// the Plugins tab and the small pieces the connector pages share. State lives on `CapabilitiesModel` itself.

import UIKit

/// The inline "Installing…" / "Installed" row of an official skill (§3.1).
struct InstallNotice: Identifiable, Hashable {
    var profile: String
    var identifier: String
    var name: String
    var bot: String
    var done: Bool
    var id: String { "\(profile)|\(identifier)" }
    var title: String {
        let title = SkillPresentation.title(name)
        return done ? String(localized: "Installed \(title)") : String(localized: "Installing \(title)…")
    }
    var message: String {
        done ? String(localized: "\(bot) can use it in new chats.") : String(localized: "For \(bot). This can take a minute.")
    }
}

enum ToolFilter: CaseIterable, Hashable {
    case all, enabled, setup

    func includes(_ item: Toolset) -> Bool {
        switch self {
        case .all: true
        case .enabled: item.enabled
        case .setup: !item.configured
        }
    }

    func title(in items: [Toolset]) -> String {
        let count = items.filter { includes($0) }.count
        switch self {
        case .all: return String(localized: "All \(count)")
        case .enabled: return String(localized: "Enabled \(count)")
        case .setup: return String(localized: "Needs Setup \(count)")
        }
    }
}

enum ToolSort: String, CaseIterable, Identifiable {
    case most, least, name
    var id: String { rawValue }
    var title: String {
        switch self {
        case .most: String(localized: "Most Used")
        case .least: String(localized: "Least Used")
        case .name: "A–Z"
        }
    }
    static var saved: ToolSort { UserDefaults.standard.string(forKey: "capabilities.tools.sort").flatMap(ToolSort.init(rawValue:)) ?? .most }
}

extension CapabilitiesModel {
    static func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
    /// A catalog's search field: "Search 12 apps", "Search 1 app", or "Search apps" before the list has loaded.
    static func searchApps(_ n: Int) -> String {
        guard n > 0 else { return String(localized: "Search apps") }
        return n == 1 ? String(localized: "Search 1 app") : String(localized: "Search \(n) apps")
    }

    // MARK: Skills: Disable Unused (§3.2)

    /// Enabled skills with a real zero use count, in the list's order. Never the search's filter.
    var unusedSkills: [SkillInfo] { (skills ?? []).filter { $0.enabled && $0.usage == 0 } }
    /// False when no row carries a use count: the command is then not offered at all (DECISION 3.2-a).
    var hasUsage: Bool { (skills ?? []).contains { $0.usage != nil } }

    func disableUnused() {
        let unused = unusedSkills
        guard !unused.isEmpty, disabling == nil, canEditSkills else { return }
        let bot = botName, scope = marketScope
        TextPrompt.confirm(title: String(localized: "Turn Off \(Self.plural(unused.count, String(localized: "Unused Skill"), String(localized: "Unused Skills"))) for \(bot)?"),
                           message: String(localized: "These skills have never been used. You can turn any of them back on."), action: String(localized: "Turn Off"),
                           from: presenter) { [weak self] in
            guard let self, self.marketScope == scope else { return }
            let remaining = Set(self.unusedSkills.map(\.name))
            self.runDisable(unused.filter { remaining.contains($0.name) })
        }
    }

    private func runDisable(_ unused: [SkillInfo]) {
        guard let service, canEditSkills, disabling == nil, !unused.isEmpty else { return }
        let scope = marketScope, profile = self.profile
        work[profile, default: MarketWork()].disabling = (0, unused.count)
        skillsNotice = nil
        Task {
            defer { work[profile]?.disabling = nil }
            var done = 0
            for skill in unused {
                guard isMarketAccount, service === self.service else { return }
                do {
                    try await service.setSkill(skill.name, enabled: false, profile: profile)
                    done += 1
                    invalidateSkills(for: profile)
                    work[profile]?.disabling = (done, unused.count)
                    if marketScope == scope { flip(skill.name, false) }
                } catch {
                    guard marketScope == scope else { return }
                    let reason = CapabilitiesStore.detail(error)
                    AppLog.note("plugins", "disable unused: stopped after \(done) of \(unused.count), \(skill.name) failed: \(reason)")
                    FailureAlert.present(title: String(localized: "Couldn’t Turn Off \(skill.name)"), reason: reason, detail: "\(error)", from: presenter)
                    await reloadSkills()
                    return
                }
            }
            guard marketScope == scope else { return }
            Haptics.play(.success)
            AppLog.trace("plugins", "disable unused: turned off \(done) skills")
            flash(String(localized: "Updated \(Self.plural(done, String(localized: "item"), String(localized: "items"))) for new chats.")) { $0.skillsNotice = $1 } read: { $0.skillsNotice }
            await reloadSkills()
        }
    }

    /// Shows a notice for 4 s.
    func flash(_ text: String, set: @escaping (CapabilitiesModel, String?) -> Void, read: @escaping (CapabilitiesModel) -> String?) {
        let scope = marketScope
        set(self, text)
        InkBotAnnounce.say(text)
        Task {
            try? await Task.sleep(for: .seconds(4))
            if marketScope == scope, read(self) == text { set(self, nil) }
        }
    }

    // MARK: Tools (§4)

    var canEditTools: Bool {
        isMarketAccount && isConnected && store != nil && !readOnly && toolsets != nil && refreshFailed != .tools
    }

    /// A new page can paint the last list before its first request. It still refreshes on appear.
    func seedTools() {
        guard isMarketAccount, toolsets == nil, let cached = store?.recentTools, cached.profile == profile,
              Date().timeIntervalSince(cached.at) < 30 else { return }
        toolsets = cached.list
        toolUsage = cached.usage
        toolCache[profile] = cached.list
    }

    func reloadTools() async {
        guard isMarketAccount, let store else { return }
        guard isConnected else { waitForLink(); return }
        toolsRevision += 1
        let revision = toolsRevision
        let profile = self.profile
        func current() -> Bool {
            revision == toolsRevision && profile == self.profile && store === self.store && isMarketAccount && !Task.isCancelled
        }
        do {
            let list = try await QueryRetry.read { try await store.toolsets(profile) }.filter { !Toolset.hidden.contains($0.name) }
            guard current() else { return }
            let pending = toolToggling
            let merged = list.map { item in
                guard pending.contains(item.name), let local = toolsets?.first(where: { $0.name == item.name }) else { return item }
                var live = item
                live.enabled = local.enabled
                return live
            }
            toolsets = merged
            toolCache[profile] = merged
            store.recentTools = (profile, Date(), list, toolUsage)
            toolsError = nil
            toolsTooOld = false
            if refreshFailed == .tools { refreshFailed = nil }
            stamp("tools", profile)
            AppLog.trace("plugins", "toolsets load \(AppLog.tag(profile)): \(list.count)")
        } catch {
            guard current() else { return }
            loadedAt["tools|\(profile)"] = nil
            if CapabilitiesStore.isNotFound(error) {
                toolsTooOld = true
                toolsets = nil
                toolCache[profile] = nil
                if store.recentTools?.profile == profile { store.recentTools = nil }
                return
            }
            if toolsets == nil { toolsError = CapabilitiesStore.detail(error) }
            else { refreshFailed = .tools }
            AppLog.note("plugins", "toolsets load \(AppLog.tag(profile)) failed: \(CapabilitiesStore.detail(error))")
            if !isConnected { waitForLink() }
            return
        }
        // Usage is best effort: a failure never shows an error; the list falls back to A–Z and "N tools".
        if let cached = usageCache[profile], Date().timeIntervalSince(cached.at) < 600 { toolUsage = cached.counts; return }
        let counts = try? await QueryRetry.read { try await store.toolUsage(profile) }
        guard current() else { return }
        toolUsage = counts
        if let counts {
            usageCache[profile] = (Date(), counts)
            if store.recentTools?.profile == profile { store.recentTools?.usage = counts }
        }
    }

    func calls(_ toolset: Toolset) -> Int { toolset.tools.reduce(0) { $0 + (toolUsage?[$1] ?? 0) } }

    /// Use the same language for usage counts here and in Skills.
    func toolMeta(_ toolset: Toolset) -> String {
        let used = calls(toolset)
        if used > 0 { return used == 1 ? String(localized: "Used 1 time") : String(localized: "Used \(used) times") }
        return toolset.tools.count == 1 ? String(localized: "1 tool") : String(localized: "\(toolset.tools.count) tools")
    }

    var effectiveSort: ToolSort { toolUsage == nil ? .name : toolSort }

    var shownToolsets: [Toolset] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = (toolsets ?? []).filter { set in
            // The tabs are hidden while searching. Search across them and restore the selection on clear.
            if q.isEmpty { return toolFilter.includes(set) }
            let fields = [set.name, set.label, set.description, set.directoryTitle, set.directoryPurpose] + set.tools
            return fields.contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
        func byName(_ a: Toolset, _ b: Toolset) -> Bool { a.directoryTitle.localizedCaseInsensitiveCompare(b.directoryTitle) == .orderedAscending }
        switch effectiveSort {
        case .name: return list.sorted(by: byName)
        case .most: return list.sorted { calls($0) != calls($1) ? calls($0) > calls($1) : byName($0, $1) }
        case .least: return list.sorted { calls($0) != calls($1) ? calls($0) < calls($1) : byName($0, $1) }
        }
    }

    var allToolsOn: Bool { !(toolsets ?? []).isEmpty && (toolsets ?? []).allSatisfy(\.enabled) }

    func setToolset(_ toolset: Toolset, enabled: Bool) {
        guard canEditTools, let store, !toolToggling.contains(toolset.name), toolset.enabled != enabled else { return }
        let scope = marketScope
        let profile = self.profile
        Haptics.play(.selection)
        work[profile, default: MarketWork()].toolToggling.insert(toolset.name)
        flipTool(toolset.name, enabled, profile: profile)
        Task {
            defer { work[profile]?.toolToggling.remove(toolset.name) }
            do {
                try await store.setToolset(toolset.name, enabled: enabled, profile: profile)
                flipTool(toolset.name, enabled, profile: profile, confirmed: true)
                AppLog.trace("plugins", "toolset \(toolset.name) set enabled \(enabled)")
            } catch {
                flipTool(toolset.name, toolset.enabled, profile: profile)
                guard marketScope == scope else { return }
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "toolset \(toolset.name) set enabled \(enabled) failed: \(reason)")
                FailureAlert.present(title: String(localized: "Couldn’t Update \(toolset.directoryTitle)"), reason: reason, detail: "\(error)", from: presenter)
            }
        }
    }

    private func flipTool(_ name: String, _ enabled: Bool, profile: String, confirmed: Bool = false) {
        guard isMarketAccount else { return }
        if confirmed, let store, store.recentTools?.profile == profile,
           let index = store.recentTools?.list.firstIndex(where: { $0.name == name }) {
            store.recentTools?.list[index].enabled = enabled
        }
        var items = profile == self.profile ? toolsets : toolCache[profile]
        guard let index = items?.firstIndex(where: { $0.name == name }) else { return }
        items?[index].enabled = enabled
        toolCache[profile] = items
        if profile == self.profile { toolsets = items }
    }

    func setAllTools(_ enabled: Bool) {
        guard canEditTools else { return }
        let bot = botName, scope = marketScope
        if enabled { runAllTools(true); return }
        TextPrompt.confirm(title: String(localized: "Turn Off All Tools for \(bot)?"), message: String(localized: "\(bot) won’t be able to use any tools in new chats."),
                           action: "Turn Off", from: presenter) { [weak self] in
            guard let self, self.marketScope == scope else { return }
            self.runAllTools(false)
        }
    }

    private func runAllTools(_ enabled: Bool) {
        guard canEditTools, let store, toolToggling.isEmpty else { return }
        let differing = (toolsets ?? []).filter { $0.enabled != enabled }
        let profile = self.profile, scope = marketScope
        work[profile, default: MarketWork()].toolToggling = Set(differing.map(\.name))
        Task {
            defer { work[profile]?.toolToggling = [] }
            for toolset in differing {
                guard store === self.store, isMarketAccount else { return }
                do {
                    try await store.setToolset(toolset.name, enabled: enabled, profile: profile)
                    flipTool(toolset.name, enabled, profile: profile, confirmed: true)
                    work[profile]?.toolToggling.remove(toolset.name)
                } catch {
                    guard marketScope == scope else { return }
                    FailureAlert.present(title: String(localized: "Couldn’t Update \(toolset.directoryTitle)"), reason: CapabilitiesStore.detail(error), detail: "\(error)", from: presenter)
                    return
                }
            }
        }
    }

    // MARK: Plugins (§9)

    /// Use this gateway's recent rows first. On cold launch the add-on cache can supply names and
    /// versions only. Neither source marks the list fresh, so the gateway still gets a live read.
    func seedPluginList() {
        guard isMarketAccount, plugins == nil, !pluginsUnavailable, let store else { return }
        if let recent = store.recentPlugins(profile, maxAge: 30) {
            plugins = recent.filter { !PluginCatalogEntry.isRetired($0.name) }
            pluginPreview = nil
            pluginsError = nil
        } else {
            pluginPreview = store.pluginLists.entry(account: store.client.account, profile: profile)?
                .plugins.filter { !PluginCatalogEntry.isRetired($0.name) }
        }
    }

    func reloadPlugins() async {
        guard let store, isMarketAccount else { return }
        guard isConnected else { waitForLink(); return }
        let scope = marketScope, profile = self.profile
        pluginRevision += 1
        let revision = pluginRevision
        pluginsLoading = true
        defer { if pluginRevision == revision { pluginsLoading = false } }
        let generation = store.pluginListGeneration[profile] ?? 0
        do {
            let list = try await QueryRetry.read { try await store.plugins(profile, concurrent: true) }.filter { !PluginCatalogEntry.isRetired($0.name) }
            guard scope == marketScope, revision == pluginRevision, !Task.isCancelled else { return }
            guard generation == (store.pluginListGeneration[profile] ?? 0) else {
                // A mutation made the in-flight answer obsolete. A first visit still needs its initial rows.
                if plugins == nil { Task { await reloadPlugins() } }
                return
            }
            plugins = list
            pluginPreview = nil
            pluginCache[profile] = list
            pluginsError = nil
            pluginsUnavailable = false
            if refreshFailed == .plugins { refreshFailed = nil }
            stamp("plugins", profile)
            AppLog.trace("plugins", "plugins load \(AppLog.tag(profile)): \(list.count)")
            Task { await reloadPages() }   // [plugin-pages] beside the list, not before it
        } catch {
            guard scope == marketScope, revision == pluginRevision, !Task.isCancelled else { return }
            guard generation == (store.pluginListGeneration[profile] ?? 0) else {
                if plugins == nil { Task { await reloadPlugins() } }
                return
            }
            loadedAt["plugins|\(profile)"] = nil
            if CapabilitiesStore.isUnknownMethod(error) {
                pluginsUnavailable = true
                pluginsError = nil
                if refreshFailed == .plugins { refreshFailed = nil }
                plugins = nil
                pluginPreview = nil
                pluginCache[profile] = nil
                return
            }
            pluginsUnavailable = false
            if plugins == nil { pluginsError = CapabilitiesStore.detail(error) }
            else if tab == .plugins { refreshFailed = .plugins }
            AppLog.note("plugins", "plugins load \(AppLog.tag(profile)) failed: \(CapabilitiesStore.detail(error))")
            if !isConnected { waitForLink() }
        }
    }

    // MARK: [plugin-pages] Pages the bot's plugins add

    func reloadPages() async {
        guard isMarketAccount, let client = store?.client, plugins != nil else { return }
        let scope = marketScope, profile = self.profile
        pagesRevision += 1
        let revision = pagesRevision
        let enabled = Set((plugins ?? []).filter(\.enabled).map(\.name))
        var rescanned = pagesRescanned[profile] ?? []
        do {
            let pages = try await DashboardPagesAPI.pages(client, profile: profile, installed: readOnly ? [] : enabled, rescanned: &rescanned)
            guard scope == marketScope, revision == pagesRevision, !Task.isCancelled else { return }
            pagesRescanned[profile] = rescanned
            dashboardPages = pages
            PluginPagesMore.note(pages, profile: profile, account: client.account.id)
            AppLog.trace("plugins", "plugin pages \(AppLog.tag(profile)): \(pages.count)")
        } catch {
            guard scope == marketScope, revision == pagesRevision, !Task.isCancelled else { return }
            pagesRescanned[profile] = rescanned
            AppLog.note("plugins", "plugin pages \(AppLog.tag(profile)) failed: \(CapabilitiesStore.detail(error))")
        }
    }

    /// The page a plugin of this bot adds, if it adds one (the dashboard manifest's name is the plugin's).
    func dashboardPage(for plugin: PluginInfo) -> PluginDashboardPage? {
        guard plugin.enabled else { return nil }
        return dashboardPages?.first { $0.name == plugin.name || $0.name == plugin.key }
    }

    var shownPlugins: [PluginInfo] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard let plugins, !words.isEmpty else { return plugins ?? [] }
        // As in the Marketplace, every word must match. Keep the bot's order and the original rows.
        return plugins.filter { plugin in
            let fields = [plugin.title, plugin.name, plugin.catalogName ?? "", plugin.description, plugin.cardSummary]
            return words.allSatisfy { word in
                fields.contains { $0.localizedStandardContains(word) }
            }
        }
    }

    func setPlugin(_ plugin: PluginInfo, enabled: Bool) {
        guard let store, isMarketAccount, !readOnly, isConnected, let key = plugin.key, !pluginBusy.contains(plugin.name),
              let row = plugins?.first(where: { $0.name == plugin.name && $0.key == key }), row.enabled != enabled else { return }
        let scope = marketScope, profile = self.profile
        Haptics.play(.selection)
        flipPlugin(plugin.name, enabled)
        work[profile, default: MarketWork()].pluginBusy.insert(plugin.name)
        Task {
            defer { work[profile]?.pluginBusy.remove(plugin.name) }
            do {
                let result = try await store.plugin(.toggle(key: key, enable: enabled), profile: profile)
                loadedAt["plugins|\(profile)"] = nil
                guard scope == marketScope else { return }
                flipPlugin(plugin.name, enabled)
                if !result.missingEnv.isEmpty {
                    pluginNotice = String(localized: "Add \(result.missingEnv.joined(separator: ", ")) to use \(plugin.title).")
                    pluginNoticeAction = .setUp(plugin: plugin.name)
                    pluginNeedsKeys = false
                } else if result.needsRestart {
                    pluginNotice = String(localized: "Restart your gateway to use this change.")
                    pluginNoticeAction = nil
                    pluginNeedsKeys = false
                }
                pluginWarnings[plugin.name] = result.warnings
                AppLog.trace("plugins", "plugin \(plugin.name) set enabled \(enabled), needs restart \(result.needsRestart), missing env \(result.missingEnv.count)")
            } catch {
                loadedAt["plugins|\(profile)"] = nil
                guard scope == marketScope else { pluginCache[profile] = nil; return }
                flipPlugin(plugin.name, row.enabled)
                let reason = CapabilitiesStore.detail(error)
                AppLog.note("plugins", "plugin \(plugin.name) set enabled \(enabled) failed: \(reason)")
                let title = enabled ? String(localized: "Couldn’t Turn On \(plugin.title)") : String(localized: "Couldn’t Turn Off \(plugin.title)")
                FailureAlert.present(title: title, reason: reason, detail: "\(error)", from: presenter) { [weak self] in
                    guard let self, self.marketScope == scope else { return }
                    self.setPlugin(row, enabled: enabled)
                }
            }
        }
    }

    func flipPlugin(_ name: String, _ enabled: Bool) {
        guard let index = plugins?.firstIndex(where: { $0.name == name }) else { return }
        plugins?[index].enabled = enabled
        pluginCache[profile] = plugins
    }

    // MARK: Kanban "Show in InkBot" (§9): the same device setting as Settings › Appearance › Tabs › Kanban Tab

    var kanbanShown: Bool {
        guard let account = services.account else { return false }
        switch KanbanTabOverride.value(for: account) {
        case .on: return true
        case .off: return false
        case .auto: return PagesTabs.decision(account) == .on
        }
    }

    func setKanbanShown(_ on: Bool) {
        guard let account = services.account else { return }
        Haptics.play(.selection)
        KanbanTabOverride.set(on ? .on : .off, for: account)
        kanbanTick += 1
    }
}

enum PluginNoticeAction: Hashable {
    case openKeys
    case setUp(plugin: String)
}
