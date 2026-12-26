// Discovery shares the Marketplace catalog. Opening a listing uses the row's metadata immediately,
// while images and the gateway's installed list load independently.

import SwiftUI
import UIKit

extension CapabilitiesModel {
    /// The bot's plugin installed from `entry` (by its catalog name, else a plugin of the same name).
    func installedPlugin(for entry: PluginCatalogEntry) -> PluginInfo? {
        plugins?.first { $0.catalogName == entry.name } ?? plugins?.first { $0.name == entry.name }
    }

    /// Search both lists. If a name or alias already has a matching installed row,
    /// preserve that row's actions instead of repeating the listing in Discover.
    func pluginDiscoveries(in entries: [PluginCatalogEntry]) -> [PluginCatalogEntry] {
        let names = shownPlugins.flatMap { [$0.name, $0.catalogName].compactMap(\.self) }
        let shown = Set(names + shownPluginPreview.map(\.name))
        let matches = PluginCatalogEntry.search(entries, query).filter { !shown.contains($0.name) }
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return matches }
        // A localized card must also be discoverable by the words it shows.
        let seen = shown.union(matches.map(\.name))
        let localized = entries.filter { entry in
            guard !seen.contains(entry.name), let subtitle = entry.shortPurpose else { return false }
            let fields = [entry.title, entry.category.title, subtitle, entry.maintainer]
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }
        return matches + localized
    }

    var shownPluginPreview: [PluginListCache.Plugin] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return (pluginPreview ?? []).filter { plugin in
            words.allSatisfy { plugin.name.localizedStandardContains($0) || DisplayName.title(plugin.name).localizedStandardContains($0) }
        }
    }

    /// The notice on the Plugins list after an install (Install from Git and Find Plugins say the same).
    func noteInstalled(_ result: PluginResult, name: String) {
        var text: String
        if !result.missingEnv.isEmpty {
            text = String(localized: "\(name) is installed but needs a key before it can work: \(result.missingEnv.joined(separator: ", ")). Add it now, or the plugin’s tools will fail.")
            pluginNoticeAction = .setUp(plugin: name)
        } else {
            text = String(localized: "Installed “\(name)”.") + (result.needsRestart ? String(localized: " Restart your gateway to finish.") : "")
            pluginNoticeAction = nil
        }
        if !result.warnings.isEmpty {
            var lines = result.warnings.prefix(5).map { McpEntryMask.phone.text($0) }
            if result.warnings.count > 5 { lines.append("and \(result.warnings.count - 5) more") }
            text += "\n" + lines.joined(separator: "\n")
        }
        pluginNeedsKeys = false
        pluginNotice = text
    }
}

// MARK: - On the Plugins tab

struct PluginFindSection: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter
    private var catalog: PluginCatalogStore { .shared }

    @State private var category: PluginCatalogCategory?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var query: String { model.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if query.isEmpty {
            Section {
                VStack(spacing: dp(12)) {
                    Button { router.push(MarketplaceController(model: model, router: router, kind: .plugins)) } label: {
                        marketHeader
                    }
                    .buttonStyle(InkBotPressStyle.card)
                    .accessibilityIdentifier("plugins.find.all")
                    if let entries = catalog.entries {
                        let categories = Set(entries.map(\.category))
                        if categories.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: dp(8)) {
                                    chip(nil)
                                    ForEach(PluginCatalogCategory.allCases.filter { categories.contains($0) }) { chip($0) }
                                }
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        if let entries = catalog.entries {
            let matches = model.pluginDiscoveries(in: entries)
            if query.isEmpty {
                let filtered = category.map { chosen in matches.filter { $0.category == chosen } } ?? matches
                let picks = category == nil ? PluginCatalogEntry.picks(matches, count: 8) : Array(filtered.prefix(8))
                Section {
                    if filtered.isEmpty {
                        Text("No catalog plugins available").foregroundStyle(Color.inkBotLabel2)
                            .accessibilityIdentifier("plugins.find.none")
                    }
                    ForEach(picks) { entry in
                        PluginCatalogRow(entry: entry, installed: false) { open(entry) }
                    }
                    if filtered.count > picks.count {
                        Button { router.push(MarketplaceController(model: model, router: router, kind: .plugins, category: category?.rawValue)) } label: {
                            BrowseRowLabel(title: String(localized: "Open the Marketplace"), count: entries.filter { category == nil || $0.category == category }.count)
                        }
                        .accessibilityIdentifier("plugins.find.more")
                    }
                } header: {
                    ConnectorGroupHeader(title: category?.title ?? String(localized: "Popular"), count: category == nil ? picks.count : filtered.count)
                        .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
                }
            } else if !matches.isEmpty {
                Section {
                    ForEach(matches.prefix(8)) { entry in
                        PluginCatalogRow(entry: entry, installed: model.installedPlugin(for: entry) != nil) { open(entry) }
                    }
                    if matches.count > 8 {
                        Button { router.push(MarketplaceController(model: model, router: router, kind: .plugins, query: query)) } label: {
                            BrowseRowLabel(title: String(localized: "See All Results"), count: matches.count)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("plugins.find.more")
                    }
                } header: { InkBotSectionLabel { Text("Discover Plugins") } }
            } else if model.plugins != nil, model.shownPlugins.isEmpty {
                Section {
                    Text("No Results for “\(query)”")
                        .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(4))
                        .accessibilityIdentifier("plugins.no-results")
                }
            }
        } else if let error = catalog.error, !catalog.loading {
            Section {
                if !query.isEmpty, model.plugins != nil, model.shownPlugins.isEmpty {
                    Text("No installed plugins match “\(query)”.")
                        .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(4))
                        .accessibilityIdentifier("plugins.no-results")
                }
                Text(error).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await catalog.load(force: true) } }
                    .accessibilityIdentifier("plugins.find.retry")
            }
        } else {
            Section { ForEach(0..<3, id: \.self) { _ in SkeletonLine() } }
        }
    }

    private var marketHeader: some View {
        HStack(spacing: dp(10)) {
            VStack(alignment: .leading, spacing: dp(10)) {
                Text("Plugin Marketplace")
                    .font(Font.inkBot(.title2, weight: .inkBotBold))
                HStack(spacing: dp(4)) {
                    if let count = catalog.entries?.count {
                        Text("Browse \(count) plugins")
                    } else { Text("Open the Marketplace") }
                    Image(systemName: "chevron.forward").font(Font.inkBot(.caption, weight: .semibold))
                }
                .font(Font.inkBot(.subheadline, weight: .medium))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            if !typeSize.isAccessibilitySize {
                ZStack {
                    RoundedRectangle(cornerRadius: dp(16)).fill(Color.indigo.opacity(0.40))
                        .rotationEffect(.degrees(-18)).offset(x: -dp(12))
                    RoundedRectangle(cornerRadius: dp(16)).fill(Color.indigo)
                        .overlay {
                            Image(systemName: "puzzlepiece.extension.fill")
                                .font(Font.inkBot(.largeTitle, weight: .medium)).foregroundStyle(.white)
                        }
                        .rotationEffect(.degrees(12))
                }
                .frame(width: dp(68), height: dp(68))
                .padding(.trailing, dp(8))
                .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Color.inkBotLabel)
        .padding(dp(20))
        .background(Color.inkBotGroupedCard,
                    in: RoundedRectangle(cornerRadius: dp(22), style: .continuous))
        .contentShape(Rectangle())
    }

    private func chip(_ option: PluginCatalogCategory?) -> some View {
        let active = category == option
        return Button {
            guard !active else { return }
            Haptics.play(.selection)
            category = option
        } label: {
            Text(option?.title ?? String(localized: "All"))
                .font(Font.inkBot(.footnote, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.inkBotGroupedCard : Color.inkBotLabel)
                .padding(.horizontal, dp(12)).padding(.vertical, dp(8))
                .frame(minWidth: dp(44), minHeight: dp(36))
                .background(active ? Color.inkBotLabel : Color.inkBotGroupedCard, in: Capsule())
                .frame(minHeight: dp(44)).contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.tile)
        .accessibilityIdentifier("plugins.category.\(option?.rawValue ?? "all")")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func open(_ entry: PluginCatalogEntry) {
        router.push(PluginCatalogEntryController(model: model, entry: entry, router: router))
    }
}

// MARK: - Rows

struct PluginCatalogRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: PluginCatalogEntry
    var installed: Bool
    /// [mac-tools] No chevron on a card of the Mac's Marketplace grid.
    var chevron = true
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: dp(12)) {
                PluginIcon(name: entry.name, category: entry.category, size: SkillRowMetrics.icon)
                    .frame(width: SkillRowMetrics.slot).accessibilityHidden(true)
                // [plugin-rows] Owner 2026-11-10 (design pick 6): the maker and the stars share the name's line (the
                // maker after the name, the stars or "Installed" at the trailing edge), so the row is the name and
                // its two lines of summary with no third line of small print, and it has no arrow: the whole row is
                // the button, as on Jobs and Bots. At the accessibility text sizes the byline keeps its own line.
                let edged = typeSize < .xxxLarge
                VStack(alignment: .leading, spacing: SkillRowMetrics.lineGap) {
                    HStack(alignment: .firstTextBaseline, spacing: dp(6)) {
                        Text(entry.title).font(SkillRowMetrics.titleFont).foregroundStyle(Color.inkBotLabel)   // [mac] regular on the Mac, as Skills' names (Mac polish #95)
                            .lineLimit(edged ? 2 : nil).layoutPriority(2)
                        if let tier = entry.tierWord { PluginTierBadge(words: tier).layoutPriority(1) }
                        if edged {
                            if !entry.maintainer.isEmpty {
                                Text(entry.maintainer).font(Font.inkBot(.caption)).foregroundStyle(Color(uiColor: InkBotPalette.cardNote))
                                    .lineLimit(1).truncationMode(.tail)
                            }
                            Spacer(minLength: 4)
                            Group {
                                if installed {
                                    Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(Color.inkBotGreen).labelStyle(.titleAndIcon)
                                } else if let stars = entry.stars {
                                    Text("\(Image(systemName: "star.fill")) \(stars.starWords)").foregroundStyle(Color(uiColor: InkBotPalette.cardNote))
                                }
                            }
                            .font(Font.inkBot(.caption)).lineLimit(1).fixedSize().layoutPriority(3)
                        }
                    }
                    let summary = entry.shortPurpose ?? entry.summary
                    if !summary.isEmpty {
                        Text(PluginCatalogEntry.styled(summary)).font(SkillRowMetrics.summaryFont).foregroundStyle(Color.inkBotLabel2)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : SkillRowMetrics.compact ? 1 : 2)   // [ui-sizing] Compact: one line
                    }
                    if !edged {
                        if installed {
                            Label("Installed", systemImage: "checkmark.circle.fill").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotGreen)
                                .labelStyle(.titleAndIcon)
                        } else if let line = byline {
                            // Mac polish #68: label 2 in the iOS look (label 3 read about 2.2:1); the Desktop Look's 3.
                            line.font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if chevron && !edged { SettingsChevron() }
            }
            .padding(.vertical, dp(4))
            .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.dims(0.72))
        .accessibilityIdentifier("plugin-catalog-row-\(entry.name)")
    }

    /// "mem0ai · ★ 68k"
    private var byline: Text? {
        let maker = entry.maintainer.isEmpty ? nil : Text(entry.maintainer)
        let stars = entry.stars.map { Text("\(Image(systemName: "star.fill")) \($0.starWords)") }
        switch (maker, stars) {
        case let (maker?, stars?): return Text("\(maker)  ·  \(stars)")
        case let (maker?, nil): return maker
        case let (nil, stars?): return stars
        default: return nil
        }
    }
}

struct PluginTierBadge: View {
    var words: String

    /// [marketplace] Certified wears green with a check, as on the site; the rest the tint.
    private var certified: Bool { words == String(localized: "Certified") }

    var body: some View {
        InkBotBadge(
            text: words,
            tone: certified ? .success : .accent,
            style: .soft,
            symbol: certified ? "checkmark.seal.fill" : nil
        )
        .fixedSize()
    }
}

extension PluginCatalogEntry {
    /// Catalog words with their inline Markdown (`hermes memory setup` as code, links), as the website shows them.
    static func styled(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Find Plugins page

// MARK: - A plugin's page

final class PluginCatalogEntryController: UIHostingController<InkBotScaledRoot<PluginCatalogEntryView>> {
    init(model: CapabilitiesModel, entry: PluginCatalogEntry, router: SettingsRouter) {
        let page = PluginCatalogEntryModel(parent: model, entry: entry)
        super.init(rootView: InkBotScaledRoot(PluginCatalogEntryView(page: page, router: router)))
        title = DeviceWord.isMac ? entry.title : nil
        navigationItem.largeTitleDisplayMode = .never
        page.host = self
        self.page = page
        self.router = router
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// [Mac UI check 2026-11-13] Beside the store front: its Install To is the one shown.
    func installToBeside() { page.installToBeside = true }

    private var page: PluginCatalogEntryModel!
    private var router: SettingsRouter!
    private var installOnAppear = false

    /// [marketplace] A Featured card's Install, or an install link once its sheet is up: install as the page shows.
    func installWhenShown(router: SettingsRouter) { installOnAppear = true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if installOnAppear {
            installOnAppear = false
            let scope = page.parent.marketScope
            Task { [weak self] in
                guard let self else { return }
                if page.parent.plugins == nil, !page.parent.pluginsUnavailable { await page.parent.reloadPlugins() }
                guard page.parent.marketScope == scope, viewIfLoaded?.window != nil else { return }
                page.install(router: router)
            }
        }
    }
}

@MainActor @Observable
final class PluginCatalogEntryModel {
    let parent: CapabilitiesModel
    let entry: PluginCatalogEntry
    /// [marketplace] The bot in Install To (the page's own picker changes it).
    var profile: String { parent.profile }
    /// [Mac UI check 2026-11-13] Shown beside the Mac's store front, whose own Install To pop-up is in sight: the page
    /// doesn't offer a second one.
    var installToBeside = false
    var installing = false
    var checkingInstallation = false
    var error: String?
    var uncertain = false
    var banner: UIImage?
    var expanded = false
    @ObservationIgnored weak var host: UIViewController?

    init(parent: CapabilitiesModel, entry: PluginCatalogEntry) {
        self.parent = parent
        self.entry = entry
    }

    var installed: PluginInfo? { parent.installedPlugin(for: entry) }
    var canInstall: Bool {
        !installing && !uncertain && installed == nil && !parent.readOnly && !parent.pluginsUnavailable && parent.store != nil
            && parent.isMarketAccount && parent.isConnected && parent.plugins != nil && parent.refreshFailed != .plugins
            && !PluginInstallState.running
    }

    func install(router: SettingsRouter) {
        guard canInstall, !PluginInstallState.running, let store = parent.store else { return }
        guard !PluginCatalogEntry.isRetired(entry.name) else { return }
        Haptics.play(.light)
        installing = true
        PluginInstallState.running = true
        error = nil
        let profile = self.profile, entry = self.entry, parent = self.parent, scope = self.parent.marketScope
        let start = ContinuousClock.now
        AppLog.trace("plugins", "catalog install \(entry.name) for \(AppLog.tag(profile)) started")
        Task {
            defer { installing = false; checkingInstallation = false; PluginInstallState.running = false }
            guard scope == parent.marketScope, !parent.readOnly, parent.isConnected else { return }
            do {
                let result: PluginResult
                do {
                    result = try await store.plugin(.installCatalog(name: entry.name, enable: true), profile: profile)
                } catch where Self.predatesCatalogName(error) {
                    // A Hermes from before `catalog_name` (2026-09): the same reviewed commit, by its address and pin.
                    AppLog.note("plugins", "catalog install \(entry.name): gateway predates catalog_name, installing by repo at the pin")
                    result = try await store.plugin(.install(identifier: entry.installIdentifier, force: false, enable: true,
                                                             ref: entry.sha.isEmpty ? nil : entry.sha), profile: profile)
                }
                let name = result.name ?? entry.name
                guard scope == parent.marketScope else { return }
                if let reason = PluginInstallState.refusal(result) {
                    InkBotExtensionNotice.reportElsewhere(String(localized: "Couldn’t Install Plugin"), success: false, page: host)
                    self.error = reason
                    return
                }
                parent.noteInstalled(result, name: name)
                checkingInstallation = true
                await parent.reloadPlugins()
                guard scope == parent.marketScope else { return }
                InkBotExtensionNotice.installed(result, found: parent.plugins?.contains { $0.name == name || $0.catalogName == entry.name } == true, page: host)
                AppLog.trace("plugins", "catalog install \(entry.name) ok in \(AppLog.ms(since: start)) ms, missingEnv=\(result.missingEnv.count), needsRestart=\(result.needsRestart)")
                // Straight on to the plugin's own page (its switch and settings), as a catalog connector goes to its page.
                if scope == parent.marketScope,
                   let plugin = parent.plugins?.first(where: { $0.name == name || $0.catalogName == entry.name }),
                   let host, let navigation = host.navigationController, navigation.topViewController === host,
                   !host.isMovingFromParent, !navigation.isBeingDismissed {
                    parent.showInstalledPlugins = true
                    let page = PluginPageController(model: parent, plugin: plugin, router: router)
                    var stack = navigation.viewControllers
                    // The listing alone in the right pane (two panes) stays under the plugin's page, so its Back has
                    // somewhere to go; over a list it is replaced, as before.
                    if let index = stack.firstIndex(of: host), index > 0 { stack[index] = page } else { stack.append(page) }
                    navigation.setViewControllers(stack, animated: true)
                }
            } catch {
                guard scope == parent.marketScope else { return }
                let detail = CapabilitiesStore.detail(error)
                let lower = detail.lowercased()
                if (error as? RPCError)?.code == 4090 || lower.contains("already installed") {
                    await parent.reloadPlugins()
                    guard scope == parent.marketScope else { return }
                    if installed == nil { self.error = String(localized: "\(entry.title) is already on \(HostWord.phrase) for \(parent.botName). Open Plugins to turn it on.") }
                    InkBotExtensionNotice.reportElsewhere(String(localized: "Plugin already installed"), success: true, page: host)
                    AppLog.note("plugins", "catalog install \(entry.name) refused after \(AppLog.ms(since: start)) ms: already installed")
                } else if lower.contains("timed out") || lower.contains("took too long") || error is CancellationError {
                    uncertain = true
                    InkBotExtensionNotice.reportElsewhere(String(localized: "Check the plugin list before reinstalling."), success: false, page: host)
                    AppLog.note("plugins", "catalog install \(entry.name) ended with no status after \(AppLog.ms(since: start)) ms")
                    Task {
                        try? await Task.sleep(for: .seconds(30))
                        if scope == parent.marketScope { await parent.reloadPlugins() }
                        uncertain = false
                    }
                } else {
                    self.error = String(McpEntryMask.phone.text(detail).prefix(600))
                    if InkBotExtensionNotice.showsResult(on: host) { Haptics.play(.error) }
                    InkBotExtensionNotice.reportElsewhere(String(localized: "Couldn’t Install Plugin"), success: false, page: host)
                    AppLog.note("plugins", "catalog install \(entry.name) failed after \(AppLog.ms(since: start)) ms: \(detail)")
                }
            }
        }
    }

    nonisolated static func predatesCatalogName(_ error: Error) -> Bool {
        guard let rpc = error as? RPCError else { return false }
        return rpc.code == 4019 && rpc.message.contains("identifier")
    }

    /// Open in Plugins: the plugin's page over this listing, on the stack the listing is on. (A tester, 2026-11-16, Mac:
    /// pushed through the Marketplace's own stack it took the listing's place in the right pane, and its Back, with
    /// nothing under it, did nothing.)
    func openInstalled(router: SettingsRouter) {
        guard let plugin = installed else { return }
        let page = PluginPageController(model: parent, plugin: plugin, router: router)
        guard let navigation = host?.navigationController else { router.push(page); return }
        page.navigationItem.largeTitleDisplayMode = .never
        navigation.pushViewController(page, animated: true)
    }

    /// [marketplace] The maintainer's other plugins, most stars first (the website's "More by …").
    var moreByMaker: [PluginCatalogEntry] { Array(allByMaker.filter { $0.name != entry.name }.prefix(4)) }

    /// Everything the maintainer has in the catalog, this one too (the site's "All 29 by NousResearch").
    var allByMaker: [PluginCatalogEntry] {
        guard !entry.maintainer.isEmpty else { return [] }
        return (PluginCatalogStore.shared.entries ?? []).filter { $0.maintainer == entry.maintainer }
    }

    /// [marketplace] The README at the reviewed commit, formatted.
    func readReadme(_ url: URL) {
        guard let navigation = host?.navigationController else { return }
        let page = ArtifactTextViewController(title: String(localized: "\(entry.title) README"), markdown: true, language: nil) {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.cachePolicy = .returnCacheDataElseLoad
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.fileDoesNotExist) }
            return String(decoding: data.prefix(2 * 1024 * 1024), as: UTF8.self)
        }
        navigation.pushViewController(page, animated: true)
    }

    /// The listing's picture, when it has one (GitHub-hosted, pinned to the reviewed commit).
    func loadBanner() async {
        guard banner == nil, let url = entry.image else { return }
        let request = URLRequest(url: url, timeoutInterval: 15)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 6 * 1024 * 1024 else { return }
        let image = await Task.detached(priority: .utility) { UIImage(data: data)?.preparingForDisplay() }.value
        if let image, image.size.width >= 64 { banner = image }
    }
}

struct PluginCatalogEntryView: View {
    @Bindable var page: PluginCatalogEntryModel
    let router: SettingsRouter

    private var entry: PluginCatalogEntry { page.entry }

    var body: some View {
        List { Group {
            header
            installSection
            // Remote images load after navigation. Insert them below the action to keep its hit target still.
            if let banner = page.banner {
                Section {
                    Image(uiImage: banner).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: dp(240))
                        .clipShape(RoundedRectangle(cornerRadius: dp(10)))
                        .accessibilityLabel("Picture of \(entry.title)")
                }
                .listRowInsets(EdgeInsets(top: dp(8), leading: dp(8), bottom: dp(8), trailing: dp(8)))
            }
            if let readme = entry.readmeURL {
                Section {
                    Button { page.readReadme(readme) } label: {
                        HStack {
                            Label("Read the README", systemImage: "doc.text")
                            Spacer()
                            SettingsChevron()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("plugin-catalog.readme")
                }
            }
            if let disclosure = entry.disclosure {
                Section {
                    Text(PluginCatalogEntry.styled(disclosure)).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.vertical, dp(4))
                        .accessibilityIdentifier("plugin-catalog.shares")
                } header: { InkBotSectionLabel { Text("What It Shares") } } footer: { InkBotSectionFooter {
                    Text(String(localized: "From the plugin’s catalog listing, which Nous checks."))
                } }
            }
            detailsSection
            let more = page.moreByMaker
            if !more.isEmpty {
                Section {
                    ForEach(more) { other in
                        PluginCatalogRow(entry: other, installed: page.parent.installedPlugin(for: other) != nil) {
                            router.push(PluginCatalogEntryController(model: page.parent, entry: other, router: router))
                        }
                    }
                    let all = page.allByMaker.count
                    if all > more.count + 1 {
                        Button {
                            router.push(MarketplaceController(model: page.parent, router: router, kind: .plugins, query: entry.maintainer))
                        } label: {
                            BrowseRowLabel(title: String(localized: "All by \(entry.maintainer)"), count: all)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("plugin-catalog.all-by-maker")
                    }
                } header: { InkBotSectionLabel { Text("More by \(entry.maintainer)") } } footer: { InkBotSectionFooter {
                    Text("\(page.allByMaker.count) \(page.allByMaker.count == 1 ? String(localized: "plugin") : String(localized: "plugins")) by \(entry.maintainer) in the catalog.")
                } }
            }
        }.inkBotMacSettingsRowInsets() }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        .task { await page.loadBanner() }
        .accessibilityIdentifier("plugin-catalog.page")
    }

    // MARK: Header

    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: dp(10)) {
                HStack(alignment: .center, spacing: dp(14)) {
                    PluginIcon(name: entry.name, category: entry.category, size: 60)
                    VStack(alignment: .leading, spacing: dp(6)) {
                        Text(entry.title).font(Font.inkBot(.title3, weight: .inkBotBold)).foregroundStyle(Color.inkBotLabel)
                            .fixedSize(horizontal: false, vertical: true)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: dp(6)) { badge; kindText }
                            VStack(alignment: .leading, spacing: dp(4)) { badge; kindText }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                let about = entry.about
                if let purpose = entry.shortPurpose {
                    Text(purpose).font(Font.inkBot(.body, weight: .medium)).foregroundStyle(Color.inkBotLabel)
                }
                if !about.isEmpty {
                    let long = about.count > 420 || (entry.shortPurpose != nil && about.count > 140)
                    Text(PluginCatalogEntry.styled(about)).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                        .lineLimit(long && !page.expanded ? 3 : nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    if long {
                        Button(page.expanded ? "Less" : String(localized: "More")) { InkBotMotion.withAnimation(.snappy) { page.expanded.toggle() } }
                            .font(Font.inkBot(.subheadline, weight: .semibold))
                            .buttonStyle(.borderless)
                            .foregroundStyle(Color.inkBotTint)
                            .accessibilityIdentifier("plugin-catalog.more")
                    }
                }
            }
            .padding(.vertical, dp(6))
        }
    }

    @ViewBuilder private var badge: some View {
        if let tier = entry.tierWord { PluginTierBadge(words: tier) }
    }

    private var kindText: some View {
        Text(entry.maintainer.isEmpty ? entry.category.title : String(localized: "\(entry.category.title) · by \(entry.maintainer)"))
            .font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2).lineLimit(1)
    }

    // MARK: Install

    // [marketplace] Install To stands in its own card: in the same section as the clear button row, the card ended
    // half-drawn with Desktop Look off.
    @ViewBuilder private var installSection: some View {
        if page.parent.bots.count > 1, !page.installToBeside {
            Section { MarketplaceInstallTo(model: page.parent).disabled(page.installing) }
        }
        Section {
            VStack(spacing: dp(10)) {
                if let installed = page.installed {
                    Label("Installed for \(page.parent.botName)", systemImage: "checkmark.circle.fill")
                        .font(Font.inkBot(.subheadline, weight: .semibold)).foregroundStyle(Color.inkBotGreen)
                        .accessibilityIdentifier("plugin-catalog.installed")
                    if let dashboard = page.parent.dashboardPage(for: installed) {
                        // [plugin-pages] A plugin that adds a page opens it first; Plugins is still a tap away.
                        Button {
                            PluginPagesSection.open(dashboard, model: page.parent, router: router)
                        } label: {
                            Text("Open \(dashboard.label)").font(Font.inkBot(.body, weight: .semibold))
                                .frame(maxWidth: .infinity, minHeight: dp(34))
                        }
                        .inkBotGlassProminentButtonStyle()
                        .accessibilityIdentifier("plugin-catalog.open-page")
                        Button { page.openInstalled(router: router) } label: {
                            Text("Open in Plugins").font(Font.inkBot(.subheadline, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.inkBotTint)
                        .accessibilityIdentifier("plugin-catalog.open")
                    } else {
                        Button { page.openInstalled(router: router) } label: {
                            Text("Open in Plugins").font(Font.inkBot(.body, weight: .semibold)).frame(maxWidth: .infinity, minHeight: dp(34))
                        }
                        .inkBotBorderedButtonStyle()
                        .accessibilityIdentifier("plugin-catalog.open")
                    }
                } else {
                    Button { page.install(router: router) } label: {
                        HStack(spacing: dp(8)) {
                            if page.installing { ProgressView().tint(Color.inkBotOnTintFill) }
                            Text(page.checkingInstallation ? String(localized: "Verifying installation…") : page.installing ? String(localized: "Installing…") : String(localized: "Install for \(page.parent.botName)"))
                                .font(Font.inkBot(.body, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: dp(34))
                    }
                    .inkBotGlassProminentButtonStyle()
                    .disabled(!page.canInstall)
                    .accessibilityIdentifier("plugin-catalog.install")
                    if let note = installNote {
                        Text(note.words).font(Font.inkBot(.subheadline)).foregroundStyle(note.color)
                            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("plugin-catalog.note")
                    }
                    if page.parent.isConnected, !page.parent.readOnly, !page.parent.pluginsUnavailable,
                       page.parent.pluginsError != nil || page.parent.refreshFailed == .plugins {
                        Button("Try Again") { Task { await page.parent.reloadPlugins() } }
                            .accessibilityIdentifier("plugin-catalog.retry")
                    }
                }
                MarketplaceCommand(command: entry.installCommand)   // [marketplace]
            }
            .padding(.vertical, dp(4))
            .listRowBackground(Color.clear)
        }
    }

    private var installNote: (words: String, color: Color)? {
        if let error = page.error { return (error, .red) }
        if page.uncertain {
            return (String(localized: "Hermes is still working on it, or the install stopped. The Plugins list will show it once it’s done."), .orange)
        }
        if page.parent.pluginsUnavailable { return (String(localized: "This gateway’s Hermes is too old to install plugins here. Update Hermes on \(HostWord.updateTarget)."), Color.inkBotLabel2) }
        if page.parent.readOnly { return (String(localized: "This gateway is read-only. Install from a gateway you can change."), Color.inkBotLabel2) }
        if !page.parent.isConnected { return (String(localized: "Waiting for your gateway…"), Color.inkBotLabel2) }
        if page.parent.pluginsError != nil || page.parent.refreshFailed == .plugins {
            return (String(localized: "Couldn’t Load Plugins"), Color.inkBotLabel2)
        }
        if page.parent.plugins == nil { return (String(localized: "Loading plugins…"), Color.inkBotLabel2) }
        if page.installing { return nil }
        if entry.addsDashboardPage { return (String(localized: "It adds a page you can open in InkBot."), Color.inkBotLabel2) }
        if entry.category == .desktop { return (String(localized: "This one adds to the Hermes desktop app on \(HostWord.phrase). It won’t show in InkBot."), Color.inkBotLabel2) }
        if !entry.requiresEnv.isEmpty {
            let keys = entry.requiresEnv.prefix(3).joined(separator: ", ")
            return (String(localized: "Configure after installation: \(keys)"), Color.inkBotLabel2)
        }
        return nil
    }

    // MARK: Details

    private var detailsSection: some View {
        Section {
            if !entry.maintainer.isEmpty { detail(String(localized: "Made by"), entry.maintainer) }
            if !entry.version.isEmpty || !entry.sha.isEmpty {
                detail(String(localized: "Version"), [entry.version, entry.sha.isEmpty ? "" : "commit \(entry.sha.prefix(7))"].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if let stars = entry.stars { detail(String(localized: "GitHub stars"), stars.formatted()) }
            detail(String(localized: "Works on"), entry.platformWords ?? String(localized: "Every system Hermes runs on"))
            if let hermes = entry.hermesWords { detail(String(localized: "Needs Hermes"), hermes) }
            if !entry.requiresEnv.isEmpty { detail(entry.requiresEnv.count == 1 ? "Key it needs" : "Keys it needs", entry.requiresEnv.joined(separator: ", ")) }
            if !entry.providesTools.isEmpty {
                let tools = entry.providesTools.prefix(10).joined(separator: ", ")
                detail(String(localized: "Tools it adds"), entry.providesTools.count > 10 ? "\(tools) and \(entry.providesTools.count - 10) more" : tools)
            }
            if let updated = entry.updatedAt ?? entry.addedAt {
                detail(entry.updatedAt != nil && entry.updatedAt != entry.addedAt ? "Updated" : "Listed", updated.formatted(date: .abbreviated, time: .omitted))
            }
            if let docs = entry.docsURL { link("Learn More", docs, id: "plugin-catalog.learn-more") }
            if let site = entry.pageURL { link("See in the Hermes Marketplace", site, id: "plugin-catalog.website") }
        } header: { InkBotSectionLabel { Text("Details") } } footer: { InkBotSectionFooter {
            Text(trustWords)
        } }
    }

    private var trustWords: String {
        if entry.isOfficial { return String(localized: "An official plugin, made by Nous. Hermes installs the exact version listed here.") }
        if entry.isVerified { return String(localized: "Certified: made by the company behind the service, checked by Nous. Hermes installs the exact version Nous reviewed.") }
        return String(localized: "Made by the Hermes community. Nous reviewed this exact version before listing it, and Hermes installs only that version.")
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(label).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            Text(value).foregroundStyle(Color.inkBotLabel).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, dp(4))
        .accessibilityElement(children: .combine)
    }

    private func link(_ title: String, _ url: URL, id: String) -> some View {
        Button {
            if let host = page.host { LinkOpener.open(url, from: host) }
        } label: {
            HStack {
                Text(title).foregroundStyle(Color.inkBotTint)
                Spacer()
                Image(systemName: "arrow.up.right").font(Font.inkBot(.footnote, weight: .semibold)).foregroundStyle(Color.inkBotLabel3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
