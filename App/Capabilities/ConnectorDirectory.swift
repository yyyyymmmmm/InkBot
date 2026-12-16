// The connected list and the catalog open independently. Searching spans both
// and includes managed apps from the selected agent’s Nous account.

import SwiftUI
import UIKit

extension CapabilitiesModel {
    func reloadCatalog() async {
        guard let store else { return }
        guard isConnected else { waitForLink(); return }
        let profile = self.profile
        catalogRevision += 1
        let read = catalogRevision
        catalogLoading = true
        catalogError = nil
        defer { if read == catalogRevision { catalogLoading = false } }
        let start = ContinuousClock.now
        do {
            let entries = try await QueryRetry.read { try await store.mcpCatalog(profile) }
            guard read == catalogRevision, store === self.store, !Task.isCancelled else { return }
            catalogUnsupported = entries == nil
            // Catalog and installed list are independent. Filter matching server names at display time below.
            catalog = entries.map { McpCatalog.ordered(McpCatalog.withBuiltIns($0)) } ?? []
            catalogCache[profile] = catalog
            stamp("catalog", profile)   // also when unsupported: an old gateway is not asked again on every visit
            if entries == nil {
                AppLog.trace("connect", "catalog unsupported by this gateway")
            } else {
                AppLog.trace("connect", "catalog loaded \(catalog?.count ?? 0) app(s) in \(AppLog.ms(since: start)) ms")
            }
        } catch {
            guard read == catalogRevision, store === self.store, !Task.isCancelled else { return }
            catalogError = CapabilitiesStore.detail(error)
            if catalog == nil { catalog = [] }
            loadedAt["catalog|\(profile)"] = nil
            if !isConnected { waitForLink() }
            AppLog.note("connect", "catalog load failed after \(AppLog.ms(since: start)) ms: \(CapabilitiesStore.detail(error))")
        }
    }

    /// The catalog entry a configured server came from (same name), for its logo and title.
    func catalogEntry(for server: McpServer) -> McpCatalogEntry? {
        catalog?.first { $0.name.caseInsensitiveCompare(server.name) == .orderedSame } ?? McpCatalog.builtIn(named: server.name)
    }

    func title(of server: McpServer) -> String {
        catalogEntry(for: server)?.title ?? DisplayName.title(server.name)
    }

    /// Catalog apps this bot hasn't installed (a server of the same name counts as installed).
    var catalogAvailable: [McpCatalogEntry] {
        let names = Set((servers ?? []).map { $0.name.lowercased() })
        return (catalog ?? []).filter { !$0.installed && !names.contains($0.name.lowercased()) }
    }

    var catalogPopular: [McpCatalogEntry] { Array(catalogAvailable.prefix(8)) }
}

// MARK: - The sections

struct ConnectorsSections: View {
    @Bindable var model: CapabilitiesModel
    let router: SettingsRouter
    var directoryOnly = false
    @AccessibilityFocusState private var spoken: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var query: String { directoryOnly ? "" : model.query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var managedSettled: Bool {
        guard let managed = model.managed else { return true }
        switch managed.phase {
        case .loading, .failed: return false
        default: return !managed.catalogLoading && managed.catalogFailure == nil && managed.refreshError == nil
        }
    }

    var body: some View {
        if DeviceWord.isMac && query.isEmpty {
            CapabilityTabs(options: [(String(localized: "Connected"), true), (String(localized: "Available to Connect"), false)],
                           selection: $model.showConnectedConnectors, identifier: "capabilities.connectors.tabs")
        }
        if let notice = model.serversNotice {
            Section {
                NoticeRow(text: notice, symbol: "checkmark.circle.fill", close: { model.serversNotice = nil })
                    .accessibilityIdentifier("connectors.notice")
            }
        }
        if !query.isEmpty {
            searchResults
        } else if model.showConnectedConnectors {
            connectedSection
                .onChange(of: model.spokenServer) { _, name in
                    guard let name else { return }
                    spoken = name
                    model.spokenServer = nil
                }
            if model.connectorsKnownEmpty {
                Section {
                    InkBotEmptyStateView(symbol: "powerplug", title: String(localized: "No connectors yet."), text: nil, placement: .row) {
                        Button("Browse Apps") { model.showConnectedConnectors = false }
                            .inkBotBorderedButtonStyle()
                            .accessibilityIdentifier("connectors.browse")
                    }
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("connectors.none")
                }
            }
        } else {
            catalogStatus
            if DeviceWord.isMac, model.managed?.apps.contains(where: { !$0.isMine }) != true {
                popularSection
                ManagedAppsSection(model: model, router: router, scope: .available)
            } else {
                AvailableCatalog(model: model, router: router, open: open)
                    .id(model.profile)
            }
            if model.catalog != nil, model.catalogAvailable.isEmpty, model.catalogError == nil,
               !model.catalogLoading, managedSettled,
               model.managed == nil || model.managed?.phase == .ready || ManagedAppsSection.isQuiet(model),
               model.managed?.apps.contains(where: { !$0.isMine }) != true {
                Section {
                    InkBotEmptyStateView(symbol: "powerplug", title: String(localized: "No connectors available."), text: nil, placement: .row)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("connectors.available.empty")
                }
            }
        }
    }

    // MARK: Connected

    private struct ConnectedGroup: Identifiable {
        let id: String
        let title: String
        let servers: [McpServer]
        let apps: [ManagedApp]

        var count: Int { servers.count + apps.count }
    }

    private func connectedGroups(servers: [McpServer], apps: [ManagedApp]) -> [ConnectedGroup] {
        let normal = servers.filter { ServerIssues.kind(of: $0) == nil }
        var groups = [ConnectedGroup(id: "attention", title: String(localized: "Needs Attention"),
                                     servers: servers.filter { ServerIssues.kind(of: $0) != nil },
                                     apps: apps.filter(\.needsAttention))]
        if query.isEmpty {
            groups.append(ConnectedGroup(id: "enabled", title: String(localized: "Enabled"),
                                         servers: normal.filter(\.enabled),
                                         apps: apps.filter { !$0.needsAttention && $0.state != .off }))
            groups.append(ConnectedGroup(id: "disabled", title: String(localized: "Inactive Connectors"),
                                         servers: normal.filter { !$0.enabled }, apps: apps.filter { $0.state == .off }))
        } else {
            // Search has its own managed results and keeps enabled and disabled matches together.
            groups.append(ConnectedGroup(id: "connected", title: String(localized: "Connected"), servers: normal, apps: []))
        }
        return groups.filter { $0.count > 0 }
    }

    @ViewBuilder private var connectedSection: some View {
        let servers = query.isEmpty ? model.servers ?? [] : model.shownServers
        let apps = query.isEmpty ? ManagedJoin.mine(model.managed?.apps ?? []) : []
        let groups = connectedGroups(servers: servers, apps: apps)
        if let error = model.serversError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Connectors"), reason: error) { Task { await model.reloadServers() } }
        }
        if query.isEmpty {
            ManagedAppsSection(model: model, router: router, scope: .connected)
        }
        if model.servers == nil, model.serversError == nil {
            if !model.isConnected {
                Section { Text("Waiting for your gateway…").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
            } else if apps.isEmpty {
                Section { ForEach(0..<3, id: \.self) { _ in SkeletonLine() } }
            }
        }
        ForEach(groups) { group in
            Section {
                rows(group.servers)
                if let managed = model.managed {
                    ForEach(group.apps) { app in
                        ManagedAppRow(app: app, busy: managed.busy.contains(app.slug), connecting: managed.waiting(app.slug),
                                      showDescription: true, fromCache: managed.fromCache || managed.refreshError != nil) {
                            router.push(ManagedAppController(model: model, slug: app.slug, router: router))
                        }
                    }
                }
            } header: {
                ConnectorGroupHeader(title: group.title, count: group.count)
                    .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
                    .accessibilityIdentifier("connectors.group.\(group.id)")
            } footer: {
                if query.isEmpty, groups.last?.id == group.id {
                    connectedHint(servers: servers, hasManagedApps: !apps.isEmpty)
                }
            }
        }
        if query.isEmpty, !groups.isEmpty { exploreConnectors }
    }

    @ViewBuilder private func connectedHint(servers: [McpServer], hasManagedApps: Bool) -> some View {
        VStack(alignment: .leading, spacing: dp(6)) {
            if !model.readOnly, !model.serversFromCache, model.serversError == nil,
               servers.contains(where: { $0.source != "plugin" }) {
                HStack(alignment: .firstTextBaseline, spacing: dp(8)) {
                    Image(systemName: "info.circle").accessibilityHidden(true)
                    Text("Switches apply only to \(model.botName)’s new chats.")
                }
            }
            if hasManagedApps {
                Text("Agents using the same Nous account share these connections.")
            }
        }
        .font(Font.inkBot(.footnote))
        .foregroundStyle(Color.inkBotLabel2)
        .fixedSize(horizontal: false, vertical: true)
        .listRowInsets(EdgeInsets(top: dp(10), leading: dp(4), bottom: 0, trailing: dp(4)))
    }

    private func rows(_ servers: [McpServer]) -> some View {
        let stale = model.serversFromCache || model.serversError != nil
        return ForEach(servers) { server in
            ConnectorRow(server: server, title: model.title(of: server), entry: model.catalogEntry(for: server),
                         fromCache: stale, checking: model.serversLoading,
                         busy: model.mcpToggling.contains(server.name), readOnly: model.readOnly,
                         toggle: { model.setMcp(server, enabled: $0) },
                         open: { router.push(ConnectorPageController(model: model, server: server, router: router)) })
                .accessibilityFocused($spoken, equals: server.name)
        }
    }

    @ViewBuilder private var exploreConnectors: some View {
        let directory = ConnectorDiscovery(entries: model.catalogAvailable, apps: model.managed?.apps ?? [])
        let entries = [directory.featured].compactMap { $0 } + directory.rows
        let apps = [directory.featuredApp].compactMap { $0 } + directory.managedRows
        let count = entries.count + apps.count
        if count > 0 {
            Section {
                Button {
                    Haptics.play(.selection)
                    model.showConnectedConnectors = false
                } label: {
                    HStack(spacing: dp(16)) {
                        if !typeSize.isAccessibilitySize {
                            HStack(spacing: dp(-10)) {
                                ForEach(entries.prefix(3)) { entry in
                                    CatalogLogo(entry: entry, size: 34)
                                        .background(.white, in: RoundedRectangle(cornerRadius: dp(10)))
                                        .overlay(RoundedRectangle(cornerRadius: dp(10)).stroke(.white, lineWidth: dp(2)))
                                }
                                ForEach(apps.prefix(max(0, 3 - entries.count))) { app in
                                    ManagedLogo(app: app, size: 34)
                                        .background(.white, in: RoundedRectangle(cornerRadius: dp(10)))
                                        .overlay(RoundedRectangle(cornerRadius: dp(10)).stroke(.white, lineWidth: dp(2)))
                                }
                            }
                            .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: dp(4)) {
                            Text("Explore More Connectors")
                                .font(Font.inkBot(.callout, weight: .semibold)).foregroundStyle(Color.inkBotLabel)
                            Text(count == 1 ? String(localized: "View 1 available app") : String(localized: "View \(count) available apps"))
                                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        SettingsChevron()
                    }
                    .padding(.vertical, dp(16))
                    .padding(.horizontal, dp(16))
                    .background(Color.inkBotAccentSoft.opacity(0.56), in: RoundedRectangle(cornerRadius: dp(20)))
                    .background(Color.inkBotGroupedCard, in: RoundedRectangle(cornerRadius: dp(20)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.card)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("connectors.explore")
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    @ViewBuilder private var catalogStatus: some View {
        if let error = model.catalogError {
            LoadErrorSection(title: String(localized: "Couldn’t Load Apps"), reason: error) { Task { await model.reloadCatalog() } }
        } else if model.catalog == nil, !model.isConnected, query.isEmpty {
            Section { Text("Waiting for your gateway…").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12)) }
        }
    }

    // MARK: Popular

    @ViewBuilder private var popularSection: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : typeSize >= .xLarge ? 3 : 4
        if model.catalog == nil, model.isConnected, model.catalogError == nil {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: dp(8)), count: columns), spacing: dp(12)) {
                    ForEach(0..<8, id: \.self) { _ in RoundedRectangle(cornerRadius: dp(12)).fill(Color.inkBotFill3).frame(height: dp(70)).accessibilityHidden(true) }
                }
                .padding(.vertical, dp(6))
            } header: { InkBotSectionLabel { Text("Popular") } }
        } else if !model.catalogPopular.isEmpty {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: dp(8), alignment: .top), count: columns), spacing: dp(12)) {
                    ForEach(model.catalogPopular) { entry in
                        Button { open(entry) } label: {
                            VStack(spacing: dp(6)) {
                                CatalogLogo(entry: entry, size: 44)
                                Text(entry.title).font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel).multilineTextAlignment(.center)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            }
                            .frame(maxWidth: .infinity, minHeight: dp(70))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(entry.title)
                        .accessibilityIdentifier("catalog-tile-\(entry.name)")
                    }
                }
                .padding(.vertical, dp(6))
                let all = model.catalogAvailable.count
                if all > model.catalogPopular.count {
                    Button { router.push(CatalogBrowseController(model: model, router: router)) } label: {
                        BrowseRowLabel(title: String(localized: "See All Apps"), count: all)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("See all \(all) apps")
                    .accessibilityIdentifier("connectors.all-apps")
                }
            } header: { InkBotSectionLabel { Text("Popular") } }
        }
    }

    // MARK: Search matches

    /// Search includes both tabs. Only show an empty result after all three reads
    /// have finished, and never where a missing source already offers a retry.
    @ViewBuilder private var searchResults: some View {
        connectedSection
        catalogStatus
        let matches = model.catalogAvailable.filter { $0.matches(query) }
        if !matches.isEmpty {
            if DeviceWord.isMac {
                Section {
                    ForEach(matches) { entry in
                        CatalogRow(entry: entry) { open(entry) }
                    }
                } header: { InkBotSectionLabel { Text("Available to Connect") } }
            } else {
                AvailableAppGroup(model: model, title: String(localized: "Available to Connect"), entries: matches, open: open)
            }
        }
        ManagedAppsSection(model: model, router: router, scope: .search)
        if matches.isEmpty, model.shownServers.isEmpty,
           model.managed?.apps.contains(where: { $0.matches(query) }) != true,
           model.servers != nil, model.serversError == nil, model.catalogError == nil {
            if model.catalogLoading || model.managed?.catalogLoading == true {
                Section { SkeletonLine() }
            } else if model.catalog != nil, managedSettled {
                Section {
                    Text("No Results for “\(query)”").foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(12))
                        .accessibilityIdentifier("connectors.search.empty")
                }
                ComposioSection(model: model, router: router)
            }
        }
    }

    private func open(_ entry: McpCatalogEntry, startConnecting: Bool = false) {
        router.push(CatalogAppController(model: model, entry: entry, router: router, startConnecting: startConnecting))
    }
}

/// Both catalogs share a single feature and filter. Keep their types separate:
/// a Nous account sign-in must never go through the agent's MCP installer.
struct ConnectorDiscovery {
    let categories: Set<String>
    let category: String?
    let featured: McpCatalogEntry?
    let featuredApp: ManagedApp?
    let rows: [McpCatalogEntry]
    let managedRows: [ManagedApp]

    private static let order: [ConnectorBrand: Int] = [
        .notion: 0, .figma: 1, .googledrive: 2, .todoist: 3, .canva: 4, .asana: 5, .airtable: 6,
        .googlecalendar: 7, .github: 8, .gmail: 9, .slack: 10, .linear: 11, .dropbox: 12,
    ]

    private static func rank(_ name: String, slug: String?) -> Int {
        let brand = ConnectorBrand.resolve(name: name, slugs: [slug].compactMap { $0 })
        return brand.flatMap { order[$0] } ?? Int.max
    }

    init(entries: [McpCatalogEntry], apps: [ManagedApp] = [], category: String? = nil) {
        let available = apps.filter { !$0.isMine }
        let categories = Set(entries.map(\.categoryTitle)).union(available.map(\.directoryCategory))
        let selected = category.flatMap { categories.count > 1 && categories.contains($0) ? $0 : nil }
        let ordered = entries.map { ($0, Self.rank($0.name, slug: $0.connectorSlug)) }
            .sorted { $0.1 < $1.1 }.map(\.0)
        let managed = available.map { ($0, Self.rank($0.name, slug: $0.slug)) }
            .sorted { $0.1 < $1.1 }.map(\.0)
        let showFeature = selected == nil && ordered.count + managed.count > 1
        let featured = showFeature ? ordered.first { $0.featureTitle != nil } : nil
        let featuredApp = showFeature && featured == nil
            ? managed.first { $0.state == .available && $0.directoryFeatureTitle != nil } : nil
        self.categories = categories
        self.category = selected
        self.featured = featured
        self.featuredApp = featuredApp
        self.rows = ordered.filter { $0.id != featured?.id && (selected == nil || $0.categoryTitle == selected) }
        self.managedRows = managed.filter { $0.id != featuredApp?.id && (selected == nil || $0.directoryCategory == selected) }
    }

    var title: String {
        if let category { return String(localized: "\(category) Tools") }
        return featured == nil && featuredApp == nil ? String(localized: "Available to Connect") : String(localized: "More Apps")
    }
}

private struct AvailableCatalog: View {
    let model: CapabilitiesModel
    let router: SettingsRouter
    let open: (McpCatalogEntry, Bool) -> Void
    @State private var selection: String?
    @State private var categoryPosition: String?

    var body: some View {
        let discovery = ConnectorDiscovery(entries: model.catalogAvailable, apps: model.managed?.apps ?? [], category: selection)
        if model.catalog == nil, model.isConnected, model.catalogError == nil, discovery.categories.isEmpty {
            Section {
                RoundedRectangle(cornerRadius: dp(22))
                    .fill(Color.inkBotFill3)
                    .frame(height: dp(146))
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
            }
            Section { ForEach(0..<4, id: \.self) { _ in SkeletonLine() } }
        } else {
            if discovery.featured != nil || discovery.featuredApp != nil || discovery.categories.count > 1 {
                Section {
                    VStack(spacing: dp(12)) {
                        if let entry = discovery.featured, let title = entry.featureTitle {
                            Button { open(entry, false) } label: {
                                ConnectorFeature(name: entry.title, title: title) { CatalogLogo(entry: entry, size: $0) }
                            }
                            .buttonStyle(InkBotPressStyle.card)
                            .accessibilityIdentifier("catalog-tile-\(entry.name)")
                        } else if let app = discovery.featuredApp, let title = app.directoryFeatureTitle {
                            Button {
                                router.push(ManagedAppController(model: model, slug: app.slug, router: router))
                            } label: {
                                ConnectorFeature(name: app.name, title: title) { ManagedLogo(app: app, size: $0) }
                            }
                            .buttonStyle(InkBotPressStyle.card)
                            .accessibilityIdentifier("managed-tile-\(app.slug)")
                        }
                        if discovery.categories.count > 1 { filters(discovery) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                }
            }
            if !discovery.rows.isEmpty {
                let title = discovery.managedRows.isEmpty ? discovery.title : String(localized: "For this agent")
                AvailableAppGroup(model: model, title: title, entries: discovery.rows, open: open)
            }
        }
        ManagedAppsSection(model: model, router: router, scope: .available, discovery: discovery)
            .onChange(of: discovery.categories) { _, categories in
                if let selection, !categories.contains(selection) || categories.count < 2 {
                    self.selection = nil
                    categoryPosition = "all"
                }
            }
    }

    private func filters(_ discovery: ConnectorDiscovery) -> some View {
        let titles = McpCatalog.categoryTitles
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: dp(8)) {
                chip(String(localized: "All"), category: nil, active: discovery.category == nil, id: "all")
                ForEach(titles.indices, id: \.self) { index in
                    let category = titles[index]
                    if discovery.categories.contains(category) {
                        chip(category, category: category, active: discovery.category == category, id: String(index))
                    }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $categoryPosition, anchor: .leading)
        .accessibilityIdentifier("connectors.categories")
    }

    private func chip(_ title: String, category: String?, active: Bool, id: String) -> some View {
        Button {
            guard !active else { return }
            Haptics.play(.selection)
            selection = category
        } label: {
            Text(title)
                .font(Font.inkBotSystem(size: chipSize, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.inkBotGroupedCard : Color.inkBotLabel)
                .padding(.horizontal, dp(12))
                .padding(.vertical, dp(8))
                .frame(minWidth: dp(44), minHeight: dp(36))
                .background(active ? Color.inkBotLabel : Color.inkBotGroupedCard, in: Capsule())
                .frame(minHeight: dp(44))
                .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.tile)
        .accessibilityIdentifier("connectors.category.\(id)")
        .accessibilityAddTraits(active ? .isSelected : [])
        .id(id)
    }

    @ScaledMetric(relativeTo: .footnote) private var chipSize: CGFloat = 14
}

private struct AvailableAppGroup: View {
    let model: CapabilitiesModel
    let title: String
    let entries: [McpCatalogEntry]
    let open: (McpCatalogEntry, Bool) -> Void

    var body: some View {
        Section {
            ForEach(entries) { entry in
                AvailableAppRow(title: entry.title, purpose: entry.purpose, rowID: "catalog-row-\(entry.name)",
                                connectID: "catalog-connect-\(entry.name)", readOnly: model.readOnly, busy: model.mcpToggling.contains(entry.name),
                                canConnect: model.isConnected && model.store != nil && model.servers != nil
                                    && !model.serversFromCache && model.serversError == nil,
                                open: { open(entry, $0) }) {
                    CatalogLogo(entry: entry, size: Theme.isDesktop ? 34 : 42)
                }
                .connectedRowInsets()
            }
        } header: {
            ConnectorGroupHeader(title: title, count: entries.count)
                .listRowInsets(EdgeInsets(top: 0, leading: dp(4), bottom: dp(10), trailing: dp(4)))
        }
    }
}

struct AvailableAppRow<Logo: View>: View {
    let title: String
    let purpose: String
    let rowID: String
    let connectID: String
    let readOnly: Bool
    let busy: Bool
    let canConnect: Bool
    let open: (Bool) -> Void
    @ViewBuilder var logo: () -> Logo
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .footnote) private var actionSize: CGFloat = 14

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: dp(6))) : AnyLayout(HStackLayout(spacing: dp(12)))
        layout {
            Button { open(false) } label: {
                HStack(spacing: dp(12)) {
                    logo()
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(title)
                            .font(Font.inkBot(.callout, weight: .semibold))
                            .foregroundStyle(Color.inkBotLabel)
                        if !purpose.isEmpty {
                            Text(purpose)
                                .font(Font.inkBot(.footnote))
                                .foregroundStyle(Color.inkBotLabel2)
                                .lineLimit(stacked ? nil : 2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if readOnly { SettingsChevron() }
                }
                .padding(.vertical, dp(8))
                .frame(minHeight: Theme.isDesktop ? dp(54) : dp(76))
                .contentShape(Rectangle())
            }
            .buttonStyle(InkBotPressStyle.dims(0.72))
            .accessibilityIdentifier(rowID)

            if busy {
                ProgressView().frame(minWidth: dp(60), minHeight: dp(44))
                    .accessibilityLabel("Connecting \(title)")
            } else if !readOnly {
                Button { open(true) } label: {
                    Text("Connect")
                        .font(Font.inkBotSystem(size: actionSize, weight: .semibold))
                        .foregroundStyle(Color(uiColor: UIColor(hex: scheme == .dark ? 0x92BDFF : 0x0661DF)))
                        .padding(.horizontal, dp(10))
                        .padding(.vertical, dp(8))
                        .frame(minWidth: dp(60), minHeight: dp(34))
                        .background(Color(uiColor: UIColor(hex: scheme == .dark ? 0x1A3258 : 0xEEF4FF)), in: Capsule())
                        .frame(minHeight: dp(44))
                        .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle(dim: 0.78, shrink: 0.975, disabled: 0.5))
                .fixedSize()
                .disabled(!canConnect)
                .accessibilityLabel("Connect \(title)")
                .accessibilityIdentifier(connectID)
            }
        }
        .padding(.bottom, stacked ? dp(12) : 0)
    }
}

private struct ConnectorFeature<Logo: View>: View {
    let name: String
    let title: String
    let logo: (CGFloat) -> Logo
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .title3) private var titleSize: CGFloat = 21

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: dp(12)) {
                HStack(spacing: dp(8)) {
                    logo(19)
                    Text(name).font(Font.inkBot(.footnote, weight: .semibold))
                }
                Text(title)
                    .font(Font.inkBotSystem(size: titleSize, weight: .inkBotBold))
                    .tracking(-0.6)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: dp(4)) {
                    Text("See how it works")
                    Image(systemName: "chevron.forward").font(Font.inkBot(.caption2, weight: .semibold))
                }
                .font(Font.inkBot(.footnote, weight: .semibold))
            }
            .padding(.leading, dp(20))
            .padding(.vertical, dp(20))
            .layoutPriority(2)
            Spacer(minLength: dp(6))
            if !typeSize.isAccessibilitySize {
                // Reserve the title's natural width before sizing the illustration.
                GeometryReader { proxy in
                    ConnectorFeaturePaper(logo: logo(51))
                        .scaleEffect(proxy.size.width / 143)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
                .frame(minWidth: dp(92), maxWidth: dp(143))
                .frame(height: dp(146))
                .layoutPriority(1)
            } else {
                Color.clear.frame(width: dp(12), height: 1)
            }
        }
        .frame(maxWidth: .infinity, minHeight: dp(146))
        .foregroundStyle(Color(uiColor: UIColor(hex: scheme == .dark ? 0xFFF5D9 : 0x17181B)))
        .multilineTextAlignment(.leading)
        .background {
            LinearGradient(colors: [Color(uiColor: UIColor(hex: scheme == .dark ? 0x30291F : 0xFFF4CF)),
                                    Color(uiColor: UIColor(hex: scheme == .dark ? 0x584121 : 0xFFE9A2))],
                           startPoint: .topLeading, endPoint: .trailing)
                .overlay {
                    let dots = Color(uiColor: UIColor(hex: scheme == .dark ? 0xFFDF89 : 0x8B6A1B))
                    Canvas { context, size in
                        for x in stride(from: size.width - 5, to: size.width * 0.42, by: -11) {
                            context.opacity = 0.22 * (x / size.width - 0.42) / 0.58
                            var column = Path()
                            for y in stride(from: CGFloat(5), to: size.height, by: 11) {
                                column.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
                            }
                            context.fill(column, with: .color(dots))
                        }
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: dp(22)))
        .contentShape(RoundedRectangle(cornerRadius: dp(22)))
    }
}

/// Two skewed sheets and the actual app mark, sharp at every screen scale.
private struct ConnectorFeaturePaper<Logo: View>: View {
    let logo: Logo
    private let ink = Color(uiColor: UIColor(hex: 0x25231E))
    private let page = RoundedRectangle(cornerRadius: 10)

    var body: some View {
        ZStack {
            page.fill(Color(uiColor: UIColor(hex: 0xFFCE4C)))
                .overlay(page.strokeBorder(ink, lineWidth: 1.5))
                .rotationEffect(.degrees(-8))
                .offset(x: -10, y: -2)
            page.fill(.white)
                .overlay(page.strokeBorder(ink, lineWidth: 1.5))
                .shadow(color: ink, radius: 0, x: 3, y: 3)
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(ink).frame(width: 40, height: 7).padding(.bottom, 1)
                        ForEach(0..<3, id: \.self) { index in
                            HStack(spacing: 8) {
                                check(index == 0)
                                Capsule().fill(Color(uiColor: UIColor(hex: 0xB7B9B4))).frame(width: 51, height: 4)
                            }
                        }
                    }
                    .padding(.top, 16).padding(.leading, 14)
                }
                .overlay(alignment: .bottomTrailing) {
                    logo
                        .rotationEffect(.degrees(-19))
                        .offset(x: 10, y: -6)
                }
                .rotationEffect(.degrees(10))
        }
        .frame(width: 99, height: 117)
        .offset(y: 7)
        .frame(width: 143)
        .accessibilityHidden(true)
    }

    private func check(_ checked: Bool) -> some View {
        let box = RoundedRectangle(cornerRadius: 4)
        return box.fill(checked ? Color(uiColor: UIColor(hex: 0xFFDE54)) : Color.white)
            .overlay(box.strokeBorder(ink, lineWidth: 1))
            .frame(width: 12, height: 12)
            .overlay {
                if checked {
                    Image(systemName: "checkmark")
                        .font(Font.inkBotSystem(size: 13, weight: .bold))
                        .foregroundStyle(ink)
                        .offset(x: 3, y: -2)
                }
            }
    }
}

/// [connector-rows] Owner 2026-11-10 (design pick 26): the two details are short enough for a line or two (they
/// ran to three and four); the page each opens says the rest.
/// [connectors-ux] The symbol on the quiet tile a connector without a logo has (UX study #173 kept colour tiles for
/// More's own index), in the logos' 34 pt column: one icon treatment down the page, not tiles above and bare
/// outline glyphs here.
struct ConnectorWayRow: View {
    var title: String
    var detail: String
    var symbol: String

    var body: some View {
        HStack(spacing: dp(12)) {
            ConnectorSymbolTile(name: title, symbol: symbol, size: 34)
            VStack(alignment: .leading, spacing: dp(2)) {
                Text(title).font(Font.inkBot(.body, weight: SkillRowMetrics.titleWeight)).foregroundStyle(Color.inkBotLabel)   // [mac] regular on the Mac, as Skills' names (Mac polish #95)
                Text(detail).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SettingsChevron()
        }
        .padding(.vertical, dp(4))
        .contentShape(Rectangle())
    }
}

/// [composio-row] Composio's one row on Connectors and in the Marketplace's Connectors: under a search that found
/// nothing, it says where else to look. Composio's place is its own row in More (owner 2026-11-12), not these pages.
/// It opens the Composio page: the key page first, your apps after. Hidden with the feature (`ConnectAppsFeature`).
struct ComposioSection: View {
    let model: CapabilitiesModel
    let router: SettingsRouter
    /// Read when the row shows (and again on the way back from the key page): the Keychain is not read per redraw.
    @State private var keySaved = false

    static let header = "Composio"
    static func title(keySaved: Bool) -> String { keySaved ? "Your Composio Apps" : "Use Your Composio API Key" }
    static func detail(keySaved: Bool) -> String {
        keySaved ? "Not here? Look in your Composio apps" : "Not here? Composio has hundreds more apps"
    }
    /// The row shows only when a search is typed, the page's lists have loaded, and none of them holds a match.
    static func cameUpShort(query: String, loaded: Bool, matches: Int) -> Bool { !query.isEmpty && loaded && matches == 0 }

    var body: some View {
        if ConnectAppsFeature.isOn {
            Section {
                Button { router.push(ConnectAppsScreens.makeRoot(services: model.services)) } label: {
                    ConnectorWayRow(title: Self.title(keySaved: keySaved), detail: Self.detail(keySaved: keySaved),
                                    symbol: "key")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("connectors.connect-apps")
                .onAppear { keySaved = ComposioKeychain().status().saved }
            } header: { InkBotSectionLabel { Text(Self.header) } }
        }
    }
}

struct CatalogRow: View {
    let entry: McpCatalogEntry
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: dp(12)) {
                CatalogLogo(entry: entry, size: 34)
                // [connectors-ux] the names semibold as every other row on Connectors, and the description without the
                // name it often repeats ("GitLab: issues, …")
                VStack(alignment: .leading, spacing: dp(2)) {
                    Text(entry.title).font(Font.inkBot(.body, weight: SkillRowMetrics.titleWeight)).foregroundStyle(Color.inkBotLabel)   // [mac] regular on the Mac, as Skills' names (Mac polish #95)
                    let words = entry.shortDescription
                    if !words.isEmpty {
                        Text(words).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingsChevron()
            }
            .padding(.vertical, dp(4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("catalog-row-\(entry.name)")
    }
}

// MARK: - All apps

/// [connectors-ux] Popular › See All Apps: every catalog app this bot hasn't installed, A to Z, with its own search (as
/// Managed Apps' Browse Apps page has).
final class CatalogBrowseController: SearchPageHost<InkBotScaledRoot<CatalogBrowseView>>, UISearchResultsUpdating {
    private let state = CatalogBrowseState()

    init(model: CapabilitiesModel, router: SettingsRouter) {
        let state = self.state
        super.init(rootView: InkBotScaledRoot(CatalogBrowseView(model: model, state: state, router: router)))
        title = String(localized: "All Apps")
        navigationItem.largeTitleDisplayMode = .never
        let search = UISearchController(searchResultsController: nil)
        search.obscuresBackgroundDuringPresentation = false
        search.searchResultsUpdater = self
        search.searchBar.placeholder = CapabilitiesModel.searchApps(model.catalogAvailable.count)
        search.searchBar.searchTextField.accessibilityIdentifier = "catalog.all.search"
        navigationItem.searchController = search
        PageSearchField.shownUntilIn(navigationItem)   // [main-e2e] hides on scroll once the page is in
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func updateSearchResults(for searchController: UISearchController) {
        state.query = searchController.searchBar.text ?? ""
    }
}

@MainActor @Observable final class CatalogBrowseState {
    var query = ""
}

struct CatalogBrowseView: View {
    @Bindable var model: CapabilitiesModel
    @Bindable var state: CatalogBrowseState
    let router: SettingsRouter

    var body: some View {
        let all = model.catalogAvailable.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        let shown = all.filter { $0.matches(state.query) }
        List {
            Section {
                if shown.isEmpty {
                    Text(all.isEmpty ? "Every app here is installed for \(model.botName)." : "No app matches “\(state.query)”.")
                        .foregroundStyle(Color.inkBotLabel2).padding(.vertical, dp(4))
                }
                ForEach(shown) { entry in
                    CatalogRow(entry: entry) { router.push(CatalogAppController(model: model, entry: entry, router: router)) }
                }
            } footer: { InkBotSectionFooter {
                Text("Apps Hermes ships with, approved by Nous. Installing one adds it to \(model.botName) on \(HostWord.phrase).")
            } }
        }
        .inkBotSettingsSpacing()
        .inkBotGroupedPage()
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("catalog.all")
        .inkBotMacForm(settings: model.settingsPage)   // [macpass-settings2] the list's column, not the pane's width
    }
}

// MARK: - Logos

/// A catalog app's logo: the vendor's mark from logos.composio.dev under the first slug it knows (an unknown slug
/// answers a grey placeholder with a 200, so the answer is compared with that placeholder), else the product site's
/// touch icon. This fallback only runs for apps without a bundled icon.
@MainActor final class CatalogLogoStore {
    static let shared = CatalogLogoStore()
    private let cache = NSCache<NSString, UIImage>()
    private var reads: [String: Task<UIImage?, Never>] = [:]
    private var misses: Set<String> = []
    private let diskDirectory: URL?
    /// A key no source gave a definite answer for (offline, a timeout) is not asked again before this time, so a row
    /// scrolled back into view while offline does not send its requests again.
    private var retryAfter: [String: Date] = [:]
    var retryGap: TimeInterval = 30   // tests shorten it
    /// The placeholder's bytes, read once for every row that asks at the same time; dropped when the read fails so a
    /// later lookup tries again (not before 30 s).
    private var placeholderTask: Task<Data?, Never>?
    private var placeholderFailedAt: Date?
    private let session: URLSession
    private let checksPublicDNS: Bool
    private static let maxMemoEntries = 512

    /// Redirect delegate that enforces `PublicHostPolicy.allowed` and blocks HTTP downgrades on logo fetches.
    private final class PublicRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard let next = request.url, PublicHostPolicy.publicHTTPS(next) else {
                completionHandler(nil)
                return
            }
            Task {
                guard await PublicHostPolicy.allowed(next) else {
                    completionHandler(nil)
                    return
                }
                var clean = request
                clean.httpShouldHandleCookies = false
                clean.setValue(nil, forHTTPHeaderField: "Cookie")
                clean.setValue(nil, forHTTPHeaderField: "Authorization")
                completionHandler(clean)
            }
        }
    }

    /// What one logo request came back with: a picture, a definite answer that is not one (another status, not an
    /// image), or no answer at all (offline, a timeout, a cancelled row), which is tried again next time.
    enum Fetched: Equatable { case image(Data), answered, failed }

    init(session: URLSession? = nil) {
        cache.countLimit = 160
        cache.totalCostLimit = 12 << 20
        self.checksPublicDNS = (session == nil)
        if session == nil, let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let dir = root.appendingPathComponent("CatalogLogos", isDirectory: true)
            self.diskDirectory = dir
        } else {
            self.diskDirectory = nil
        }
        self.session = session ?? {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 10
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            return URLSession(configuration: config, delegate: PublicRedirectDelegate(), delegateQueue: nil)
        }()
    }

    private func diskURL(for key: String) -> URL? {
        guard let diskDirectory else { return nil }
        let safe = key.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        let digest = MediaStore.hash(key).prefix(12)
        return diskDirectory.appendingPathComponent("\(String(safe.prefix(64)))-\(digest).png")
    }

    /// Configuration is memory-only. A miss joins the asynchronous disk/network read.
    func cachedImage(key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    private func keep(_ image: UIImage, key: String) {
        let cost = image.cgImage.map { $0.height * $0.bytesPerRow } ?? 0
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func saveToDisk(_ image: UIImage, key: String) {
        guard let url = diskURL(for: key) else { return }
        Task.detached(priority: .utility) {
            guard let data = image.pngData() else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func image(key: String, slugs: [String], site: URL?) async -> UIImage? {
        if let hit = cachedImage(key: key) { return hit }
        if misses.contains(key) { return nil }
        if let until = retryAfter[key], Date() < until { return nil }
        if let read = reads[key] { return await read.value }
        let read = Task { await self.resolve(key: key, slugs: slugs, site: site) }
        reads[key] = read
        defer { reads[key] = nil }
        return await read.value
    }

    private func resolve(key: String, slugs: [String], site: URL?) async -> UIImage? {
        if let url = diskURL(for: key) {
            let hit = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
                return image.preparingForDisplay() ?? image
            }.value
            if let hit { keep(hit, key: key); return hit }
        }
        #if DEBUG
        if ComposioClient.base != ComposioClient.productionBase {   // the stand-in serves the logos (UI tests)
            if let slug = slugs.first, let image = await ComposioLogoStore.shared.image(slug: slug, logo: "") {
                keep(image, key: key)
                return image
            }
            misses.insert(key)
            return nil
        }
        #endif
        // Only a key every source answered for is remembered as having no logo; one cut off by the network stays
        // retryable, so a row seen offline gets its logo once the network is back.
        var definite = true
        if let placeholder = await placeholder() {
            for slug in slugs {
                guard let url = URL(string: "https://logos.composio.dev/api/\(slug.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? slug)")
                else { continue }
                switch await fetch(url) {
                case .failed: definite = false
                case .answered: continue
                case .image(let data):
                    guard data != placeholder, let image = await SVGLogo.decode(data) else { continue }
                    keep(image, key: key)
                    saveToDisk(image, key: key)
                    retryAfter[key] = nil
                    return image
                }
            }
        } else {
            definite = false   // nothing to compare with: a grey placeholder would pass as the app's logo
        }
        if let site {
            for path in ["/apple-touch-icon.png", "/favicon.ico"] {
                guard let url = URL(string: path, relativeTo: site)?.absoluteURL else { continue }
                switch await fetch(url) {
                case .failed: definite = false
                case .answered: continue
                case .image(let data):
                    let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
                        guard let img = UIImage(data: data), img.size.width >= 16 else { return nil }
                        return img.preparingForDisplay() ?? img
                    }.value
                    guard let image = decoded else { continue }
                    keep(image, key: key)
                    saveToDisk(image, key: key)
                    retryAfter[key] = nil
                    return image
                }
            }
        }
        // A cancelled row (scrolled away mid-read) starts no wait: it loads when it comes back.
        if !Task.isCancelled {
            if definite {
                if misses.count >= Self.maxMemoEntries { misses.removeAll(keepingCapacity: true) }
                misses.insert(key)
            } else {
                if retryAfter.count >= Self.maxMemoEntries { retryAfter.removeAll(keepingCapacity: true) }
                retryAfter[key] = Date().addingTimeInterval(retryGap)
            }
        }
        return nil
    }

    private func placeholder() async -> Data? {
        if placeholderTask == nil {
            if let at = placeholderFailedAt, Date().timeIntervalSince(at) < 30 { return nil }
            let url = URL(string: "https://logos.composio.dev/api/hq-no-such-app-0")!
            placeholderTask = Task { if case .image(let data) = await self.fetch(url) { data } else { nil } }
        }
        guard let task = placeholderTask else { return nil }
        let data = await task.value
        if data == nil, placeholderTask == task { placeholderTask = nil; placeholderFailedAt = Date() }
        return data
    }

    func fetch(_ url: URL) async -> Fetched {
        guard PublicHostPolicy.publicHTTPS(url) else { return .answered }
        if checksPublicDNS, !(await PublicHostPolicy.allowed(url)) { return .answered }
        var req = URLRequest(url: url)
        req.httpShouldHandleCookies = false
        guard let (data, response) = try? await session.data(for: req), let http = response as? HTTPURLResponse else { return .failed }
        if http.statusCode >= 500 || http.statusCode == 429 { return .failed }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard http.statusCode == 200, data.count <= 256 * 1024, type.hasPrefix("image/") else { return .answered }
        return .image(data)
    }
}

/// Exact identifiers only. A custom server such as "github-proxy" shouldn't inherit a third-party mark.
/// These are the single-scale assets in ConnectorLogos. See docs/third-party/connector-logos.md.
nonisolated enum ConnectorBrand: String, CaseIterable {
    case ahrefs, airtable, algolia, alltrails, amplitude, asana, atlassian, attio, awsknowledge
    case betterstack, brave, buildkite, calendly, canva, circleci, clickup, close, cloudflare
    case cloudinary, comfycloud, confluence, context7, craft, datadog, deepwiki, discord
    case dropbox, exa, fal, figma, firecrawl, fireflies, gamma, github, gitlab, globalping, gmail
    case googlecalendar, googledocs, googledrive, googlemeet, googlesheets, grafana, huggingface, indeed
    case instagram, intercom, jira, kiwi, klaviyo, linear, microsoftlearn, microsoftteams
    case miro, mixpanel, monday, motherduck, n8nofficial, neon, netlify, notion
    case paypal, plaid, postman, prismapostgres, railway, rentahuman, robinhood, semgrep
    case sentry, shopify, slack, spotify, square, strava, stripe, supabase
    case tavily, telegram, todoist, trello, trivago, twelvedata, twiliodocs, unrealengine, vercel
    case webflow, whatsapp, wolfram, wordpresscom, zoom

    static func resolve(name: String, slugs: [String]) -> Self? {
        for candidate in [name] + slugs {
            let base = candidate.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let stem = base.hasSuffix("_mcp") || base.hasSuffix("-mcp") ? base.dropLast(4) : base[...]
            let key = String(stem.filter { !" _-.".contains($0) })
            switch key {
            case "bravesearch", "bravefree": return .brave
            case "falai": return .fal
            case "exaai", "exasearch": return .exa
            case "tavilysearch": return .tavily
            case "shop", "shoppay": return .shopify
            case "mondaycom": return .monday
            case "n8n": return .n8nofficial
            case "prisma": return .prismapostgres
            case "twilio": return .twiliodocs
            case "wordpress": return .wordpresscom
            case "gdrive": return .googledrive
            case "gcalendar": return .googlecalendar
            case "teams": return .microsoftteams
            default:
                if let brand = Self(rawValue: key) { return brand }
            }
        }
        return nil
    }

    /// Allow for the artwork's own transparent margins. Only round marks supplied on a backing plate.
    var scale: CGFloat {
        switch self {
        case .googledrive, .googlecalendar, .gmail, .asana, .dropbox, .brave, .exa, .fal, .firecrawl, .tavily: 0.87
        case .atlassian, .slack, .square, .shopify, .grafana, .paypal, .spotify, .jira, .confluence,
             .discord, .googlemeet, .googledocs, .twiliodocs, .attio, .microsoftteams, .telegram, .whatsapp: 0.89
        default: 1
        }
    }

    var cornerRatio: CGFloat {
        switch self {
        case .figma, .linear, .canva, .miro, .todoist: 0.26
        case .brave, .exa, .fal, .firecrawl, .tavily: 0
        case .airtable, .atlassian, .asana, .googledrive, .googlecalendar, .googledocs, .googlesheets, .googlemeet,
             .gmail, .slack, .n8nofficial, .shopify, .grafana, .paypal, .jira, .confluence, .discord, .microsoftteams,
             .buildkite, .huggingface, .gitlab, .notion, .wolfram: 0
        default: 0.24
        }
    }

    var needsLightBacking: Bool {
        switch self {
        case .exa, .github, .notion, .craft, .attio, .datadog, .intercom, .paypal, .square, .circleci, .klaviyo,
             .indeed, .unrealengine: true
        default: false
        }
    }
}

struct CatalogLogo: View {
    private let key: String
    private let name: String
    private let slugs: [String]
    private let site: URL?
    private let size: CGFloat
    private let managedLogo: String?
    private let brand: ConnectorBrand?
    @Environment(\.colorScheme) private var scheme
    @State private var loaded: (id: String, image: UIImage, darkMark: Bool)?

    private init(key: String, name: String, slugs: [String], site: URL?, size: CGFloat, managedLogo: String? = nil) {
        self.key = key
        self.name = name
        self.slugs = slugs
        self.site = site
        self.size = size
        self.managedLogo = managedLogo
        brand = ConnectorBrand.resolve(name: name, slugs: slugs)
    }

    init(name: String, slugs: [String], size: CGFloat = 34, managedLogo: String? = nil) {
        self.init(key: "slug:\(slugs.first ?? name)", name: name, slugs: slugs, site: nil, size: size, managedLogo: managedLogo)
    }

    init(entry: McpCatalogEntry, size: CGFloat = 34) {
        self.init(key: entry.name, name: entry.title, slugs: McpCatalog.logoSlugs(entry), site: McpCatalog.site(entry), size: size)
    }

    init(server: McpServer, entry: McpCatalogEntry?, size: CGFloat = 34) {
        if let entry { self.init(entry: entry, size: size); return }
        let base = server.name.lowercased()
        let site = server.url.flatMap { McpCatalog.site(McpCatalogEntry(name: server.name, description: "", source: $0, transport: "http", authType: "none",
                                                                        requiredEnv: [], args: [], postInstall: "", installed: true, enabled: true)) }
        self.init(key: "server:\(server.name)", name: server.name,
                  slugs: [base, base.replacingOccurrences(of: "[_-]", with: "", options: .regularExpression)], site: site, size: size)
    }

    var body: some View {
        let side = InkBotFont.scaled(size)
        Group {
            if let brand {
                let width = side * brand.scale
                Image("ConnectorLogos/\(brand.rawValue)")
                    .renderingMode(.original)
                    .resizable().scaledToFit()
                    .frame(width: width, height: width)
                    .clipShape(RoundedRectangle(cornerRadius: width * brand.cornerRatio))
                    .background(scheme == .dark && brand.needsLightBacking ? Color.white : Color.clear,
                                in: RoundedRectangle(cornerRadius: width * 0.24))
            } else if ConnectorSymbolTile.builtIn(name) != nil {
                ConnectorSymbolTile(name: name, size: size)
            } else {
                remoteLogo(side: side)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// Unknown apps can supply their own mark or use the existing disk and network fallback.
    private func remoteLogo(side: CGFloat) -> some View {
        let id = key + "|" + (managedLogo ?? "")
        return Group {
            if let loaded, loaded.id == id {
                let template = scheme == .dark && loaded.darkMark
                Image(uiImage: loaded.image)
                    .renderingMode(template ? .template : .original)
                    .resizable().scaledToFit()
                    .foregroundStyle(Color.inkBotLabel)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: side * 0.24))
            } else {
                ConnectorSymbolTile(name: name, size: size)
            }
        }
        .task(id: id) {
            if let managedLogo, let image = await ManagedLogoStore.shared.image(managedLogo) {
                if !Task.isCancelled { loaded = (id, image, CatalogLogoTone.isDarkMark(image)) }
                return
            }
            guard !Task.isCancelled, let image = await CatalogLogoStore.shared.image(key: key, slugs: slugs, site: site),
                  !Task.isCancelled else { return }
            loaded = (id, image, CatalogLogoTone.isDarkMark(image))
        }
    }
}

/// [mac] Stress test 2026-10-28 round 6: whether a logo is a dark one-colour mark (GitHub's black cat), which vanishes on
/// a dark tile. Read once per image from a 16 × 16 copy: its drawn pixels are dark and nearly grey.
@MainActor enum CatalogLogoTone {
    private static var known: [String: Bool] = [:]

    static func isDarkMark(_ image: UIImage, key: String? = nil) -> Bool {
        if let key, let answer = known[key] { return answer }
        let answer = measure(image)
        if let key { known[key] = answer }
        return answer
    }

    private static func measure(_ image: UIImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let cgImage = image.cgImage,
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        var count = 0, dark = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[i + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = Double(pixels[i]) / 255 / alpha, g = Double(pixels[i + 1]) / 255 / alpha, b = Double(pixels[i + 2]) / 255 / alpha
            count += 1
            let spread = max(r, g, b) - min(r, g, b)
            if (r + g + b) / 3 < 0.3, spread < 0.15 { dark += 1 }
        }
        // Mostly dark grey drawn pixels, and the mark doesn't fill its square (a logo on its own opaque box keeps it).
        return count > 0 && count < side * side * 9 / 10 && Double(dark) / Double(count) > 0.8
    }
}

// MARK: - App page

final class CatalogAppController: UIHostingController<InkBotScaledRoot<CatalogAppView>> {
    private var startConnecting: Bool

    init(model: CapabilitiesModel, entry: McpCatalogEntry, router: SettingsRouter, startConnecting: Bool = false) {
        let page = CatalogAppModel(parent: model, entry: entry)
        self.startConnecting = startConnecting
        super.init(rootView: InkBotScaledRoot(CatalogAppView(page: page, router: router)))
        title = DeviceWord.isMac ? entry.title : nil
        navigationItem.largeTitleDisplayMode = .never
        page.host = self
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard startConnecting else { return }
        startConnecting = false
        rootView.startConnecting = true
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

@MainActor @Observable
final class CatalogAppModel {
    let parent: CapabilitiesModel
    let entry: McpCatalogEntry
    let profile: String
    let agentName: String
    @ObservationIgnored private weak var originalStore: CapabilitiesStore?
    var suggestion: String?
    var values: [String: String] = [:]
    var installing = false
    var error: String?
    @ObservationIgnored weak var host: UIViewController?

    init(parent: CapabilitiesModel, entry: McpCatalogEntry) {
        self.parent = parent
        self.entry = entry
        profile = parent.profile
        agentName = parent.botName
        originalStore = parent.store
    }

    var missing: [String] {
        entry.requiredEnv.filter { $0.required && (values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map(\.prompt)
    }
    /// The catalog may arrive first. Its details open immediately, but a duplicate install
    /// must not replace an existing connector while the agent’s list is being confirmed.
    var alreadyInstalled: Bool {
        entry.installed || parent.servers?.contains { $0.name.caseInsensitiveCompare(entry.name) == .orderedSame } == true
            || parent.catalog?.contains { $0.installed && $0.name.caseInsensitiveCompare(entry.name) == .orderedSame } == true
    }

    var sameAgent: Bool { parent.profile == profile && originalStore != nil && parent.store === originalStore }

    /// Bind a configurable endpoint (for example n8n) to the exact address confirmed on this page.
    /// Keep credentials and other environment keys out of the entry passed to the next screen.
    var confirmedEntry: McpCatalogEntry {
        var confirmed = entry
        if let key = entry.requiredEnv.first(where: { McpCatalog.isAddress($0) && entry.url == "${\($0.name)}" }),
           let address = values[key.name]?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty {
            confirmed.url = address
        }
        return confirmed
    }

    var canInstall: Bool {
        !installing && !parent.readOnly && sameAgent
            && !parent.mcpToggling.contains(entry.name) && missing.isEmpty
            && parent.isConnected && parent.servers != nil && !parent.serversFromCache && parent.serversError == nil && !alreadyInstalled
    }

    func install(router: SettingsRouter) {
        guard canInstall, let store = parent.store else { return }
        Haptics.play(.light)
        installing = true
        // Hold the same per-server lock as the list switch, even if a second detail opens during installation.
        parent.mcpToggling.insert(entry.name)
        error = nil
        let suggestion = self.suggestion
        let confirmed = confirmedEntry
        let keys = Set(entry.requiredEnv.map(\.name))
        let env = values.filter { keys.contains($0.key) }.compactMapValues { value -> String? in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let start = ContinuousClock.now
        Task {
            defer { installing = false }
            do {
                defer { parent.mcpToggling.remove(entry.name) }
                guard parent.profile == profile, parent.store === store, !parent.readOnly, parent.isConnected,
                      !parent.serversFromCache, parent.serversError == nil, !alreadyInstalled else { return }
                try await store.installCatalog(entry.name, env: env, profile: profile, builtIn: entry.builtIn)
                values.removeAll()
                guard parent.profile == profile, parent.store === store else { return }
                // The directory can refresh independently. Only the gateway's configured server may start OAuth.
                Task { [parent, profile] in
                    guard parent.profile == profile, parent.store === store else { return }
                    await parent.reloadCatalog()
                }
                await parent.reloadServers()
            } catch {
                guard parent.profile == profile, parent.store === store else { return }
                Haptics.play(.error)
                self.error = McpEntryMask.phone.text(CapabilitiesStore.detail(error))
                AppLog.note("connect", "catalog install \(entry.name) failed after \(AppLog.ms(since: start)) ms")
                return
            }
            guard parent.profile == profile, parent.store === store else { return }
            AppLog.trace("connect", "catalog install \(entry.name) ok in \(AppLog.ms(since: start)) ms, \(env.count) key(s) set")
            // An install may finish after Back. Do not replace another page or start a browser in the background.
            guard let host, let navigation = host.navigationController, navigation.topViewController === host,
                  !host.isMovingFromParent, !navigation.isBeingDismissed else { return }
            parent.showConnectedConnectors = true
            guard parent.isConnected, !parent.serversFromCache, parent.serversError == nil,
                  let server = parent.servers?.first(where: { $0.name == entry.name }) else {
                parent.serversNotice = entry.needsSignIn && !McpCatalog.supportsOptionalSignIn(entry.name, url: entry.url)
                    ? String(localized: "\(entry.title) is installed for \(agentName). Sign in below to finish.")
                    : String(localized: "\(entry.title) is installed for \(agentName).")
                navigation.popViewController(animated: true)
                return
            }
            parent.serversNotice = nil
            let page = ConnectorPageController(model: parent, server: server, router: router,
                                               installed: confirmed, suggestion: suggestion)
            navigation.setViewControllers(Array(navigation.viewControllers.dropLast()) + [page], animated: true)
        }
    }
}

// MARK: - Details shared by available and connected apps

struct ConnectorAppHero<Logo: View>: View {
    let title: String
    let category: String
    let status: String
    let purpose: String
    var statusID = "connector-page-status"
    @ViewBuilder var logo: () -> Logo

    var body: some View {
        VStack(alignment: .leading, spacing: dp(14)) {
            HStack(spacing: dp(16)) {
                logo().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: dp(4)) {
                    Text(title)
                        .font(Font.inkBot(.title, weight: .inkBotBold))
                        .foregroundStyle(Color.inkBotLabel)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: dp(4)) {
                        if !category.isEmpty {
                            Text(category)
                            if !status.isEmpty { Text(verbatim: "·").accessibilityHidden(true) }
                        }
                        Text(status).accessibilityIdentifier(statusID)
                    }
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotLabel2)
                }
            }
            if !purpose.isEmpty {
                Text(purpose)
                    .font(Font.inkBot(.subheadline))
                    .foregroundStyle(Color.inkBotDetail)
                    .lineSpacing(dp(4))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, dp(2))
    }
}

struct ConnectorDetailSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: dp(10)) {
            if !title.isEmpty {
                Text(title)
                    .font(Font.inkBot(.title3, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .padding(.horizontal, dp(4))
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.inkBotGroupedCard)
                .clipShape(RoundedRectangle(cornerRadius: dp(20), style: .continuous))
        }
    }
}

struct ConnectorDetailDivider: View {
    var body: some View {
        Divider().overlay(Color.inkBotStroke).padding(.leading, dp(16))
    }
}

struct ConnectorDetailRow: View {
    let icon: String
    let title: String
    let value: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: dp(12)) {
                Image(systemName: icon)
                    .font(Font.inkBot(.body))
                    .foregroundStyle(Color.inkBotLabel2)
                    .frame(width: dp(20))
                    .accessibilityHidden(true)
                InkBotResponsiveRow(spacing: dp(4), verticalSpacing: dp(4)) {
                    Text(title).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel)
                } trailing: {
                    Text(value).font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                }
                Image(systemName: "chevron.forward")
                    .font(Font.inkBot(.caption, weight: .medium))
                    .foregroundStyle(Color.inkBotLabel3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, dp(16))
            .padding(.vertical, dp(12))
            .frame(maxWidth: .infinity, minHeight: dp(52))
            .contentShape(Rectangle())
        }
        .buttonStyle(InkBotPressStyle.row)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
    }
}

struct ConnectorExamples: View {
    let examples: [String]
    let identifier: String
    let action: (String) -> Void

    var body: some View {
        if !examples.isEmpty {
            ConnectorDetailSection(title: String(localized: "Try asking")) {
                ForEach(examples.indices, id: \.self) { index in
                    if index != examples.startIndex { ConnectorDetailDivider() }
                    Button { action(examples[index]) } label: {
                        HStack(spacing: dp(12)) {
                            Text(examples[index])
                                .multilineTextAlignment(.leading)
                                .font(Font.inkBot(.subheadline))
                                .foregroundStyle(Color.inkBotLabel)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(Font.inkBot(.body))
                                .foregroundStyle(Color.inkBotTintText)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, dp(16))
                        .padding(.vertical, dp(12))
                        .frame(maxWidth: .infinity, minHeight: dp(52))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(InkBotPressStyle(pressedFill: Color(uiColor: InkBotPalette.cellPressed), disabled: InkBotAlpha.disabled))
                    .accessibilityIdentifier("\(identifier).\(index)")
                }
            }
        }
    }
}

struct ConnectorActionBar<Caption: View>: View {
    let title: String
    let working: Bool
    let enabled: Bool
    let identifier: String
    let action: () -> Void
    @ViewBuilder var caption: () -> Caption

    var body: some View {
        VStack(spacing: dp(10)) {
            caption()
                .font(Font.inkBot(.caption))
                .foregroundStyle(Color.inkBotLabel2)
                .multilineTextAlignment(.center)
            Button(action: action) {
                HStack(spacing: dp(8)) {
                    if working { ProgressView().tint(Color.inkBotOnTintFill) }
                    Text(title)
                }
                .frame(minHeight: dp(26))
            }
            .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
            .disabled(!enabled || working)
            .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, dp(20))
        .padding(.vertical, dp(12))
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .background(Color.inkBotGroupedCard)
        .overlay(alignment: .top) { Divider() }
    }
}

struct CatalogAppView: View {
    @Bindable var page: CatalogAppModel
    let router: SettingsRouter
    var startConnecting = false

    private enum Panel: String, Identifiable {
        case agent, permissions, signIn, source, confirm
        var id: String { rawValue }
    }

    // Wait for dismissal before changing the navigation stack or presenting browser sign-in.
    private enum NextStep { case install, discardExample, select(String), learnMore(URL) }
    @State private var panel: Panel?
    @State private var nextStep: NextStep?
    @FocusState private var focusedKey: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var entry: McpCatalogEntry { page.entry }
    private var runsCode: Bool { entry.command != nil || entry.needsBuild }
    private var optionalSignIn: Bool { McpCatalog.supportsOptionalSignIn(entry.name, url: entry.url) }
    private var hasCredentials: Bool { entry.requiredEnv.contains { !McpCatalog.isAddress($0) } }
    private var canConfigure: Bool { page.sameAgent && !page.installing && !page.alreadyInstalled && !page.parent.readOnly }
    private var canSwitchAgents: Bool {
        guard let directory = page.parent.presenter as? CapabilitiesViewController else { return false }
        return page.sameAgent && !page.installing && page.parent.tab == .connectors && !directory.rootView.botLocked
    }

    private var signInMethod: String {
        if entry.needsSignIn {
            return optionalSignIn ? String(localized: "Optional sign-in") : String(localized: "Browser authorization")
        }
        if hasCredentials { return String(localized: "Credentials") }
        return String(localized: "No browser sign-in")
    }

    private var signInSummary: String {
        if entry.needsSignIn {
            return optionalSignIn
                ? String(localized: "You can sign in after connecting.")
                : String(localized: "After it installs, you’ll sign in to \(entry.title) in your browser.")
        }
        if hasCredentials { return String(localized: "Enter your credentials in Connection Settings on this page.") }
        return String(localized: "No browser sign-in needed")
    }

    private var permissions: String {
        if entry.needsSignIn {
            return String(localized: "Review the requested permissions on \(entry.title)’s authorization page before granting access.")
        }
        if hasCredentials {
            return String(localized: "Access depends on the credentials you provide. Check their permissions with \(entry.title) before connecting.")
        }
        return String(localized: "The catalog doesn’t list individual permissions. Check the provider’s documentation before connecting.")
    }

    private var actionTitle: String {
        if page.installing {
            return entry.needsBuild ? String(localized: "Installing… (this can take a few minutes)") : String(localized: "Installing…")
        }
        if page.alreadyInstalled { return String(localized: "Installed") }
        return runsCode ? String(localized: "Install \(entry.title)") : String(localized: "Connect \(entry.title)")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: dp(16)) {
                ConnectorAppHero(title: entry.title, category: entry.categoryTitle,
                                 status: page.alreadyInstalled ? String(localized: "Installed") : String(localized: "Not connected yet"),
                                 purpose: entry.detailPurpose(agentName: page.agentName)) {
                    CatalogLogo(entry: entry, size: 66)
                }
                if !entry.requiredEnv.isEmpty { keysSection }
                ConnectorExamples(examples: entry.examples, identifier: "catalog-app.example") { example in
                    page.suggestion = example
                    requestConnection()
                }
                .disabled(!canConfigure)
                accessSection
                if runsCode {
                    ConnectorDetailSection(title: String(localized: "Installation")) {
                        installationDetails.padding(dp(16))
                    }
                }
                ConnectorDetailSection(title: String(localized: "About This Connection")) {
                    ConnectorDetailRow(icon: "info.circle", title: String(localized: "Source and details"),
                                       value: entry.builtIn ? String(localized: "Official integration") : String(localized: "Hermes catalog")) {
                        panel = .source
                    }
                    .disabled(page.installing)
                    .accessibilityIdentifier("catalog-app.details")
                }
            }
            .padding(.horizontal, dp(20))
            .padding(.top, dp(4))
            .padding(.bottom, dp(16))
            .frame(maxWidth: 600)
        }
        .background(Color.inkBotGroupedPage.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("catalog-app.page")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConnectorActionBar(title: actionTitle, working: page.installing, enabled: page.canInstall,
                               identifier: "catalog-app.install", action: requestConnection) {
                actionCaption
            }
        }
        .sheet(item: $panel, onDismiss: continueAfterDismissal) { panel in
            sheet(for: panel)
        }
        .onChange(of: startConnecting, initial: true) { _, requested in
            if requested && !runsCode && entry.requiredEnv.isEmpty { requestConnection() }
        }
        .onChange(of: page.sameAgent) { _, current in
            guard !current else { return }
            nextStep = nil
            panel = nil
            page.values.removeAll()
            page.suggestion = nil
        }
    }

    private var accessSection: some View {
        ConnectorDetailSection(title: String(localized: "Access Scope")) {
            ConnectorDetailRow(icon: "person", title: String(localized: "Current agent"), value: page.agentName) {
                panel = .agent
            }
            .accessibilityIdentifier("catalog-app.agent")
            ConnectorDetailDivider()
            ConnectorDetailRow(icon: "checkmark.shield", title: String(localized: "Required permissions"), value: String(localized: "Review access")) {
                panel = .permissions
            }
            .accessibilityIdentifier("catalog-app.permissions")
            ConnectorDetailDivider()
            ConnectorDetailRow(icon: "macwindow", title: String(localized: "Sign-in method"), value: signInMethod) {
                panel = .signIn
            }
            .accessibilityIdentifier("catalog-app.sign-in")
        }
        .disabled(page.installing)
    }

    private var keysSection: some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            ConnectorDetailSection(title: String(localized: "Connection Settings")) {
                ForEach(entry.requiredEnv, id: \.name) { key in
                    if key.name != entry.requiredEnv.first?.name { ConnectorDetailDivider() }
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text(key.prompt).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
                            .fixedSize(horizontal: false, vertical: true)
                        let value = Binding(get: { page.values[key.name] ?? "" }, set: { page.values[key.name] = $0 })
                        let hint = key.required ? String(localized: "Required") : String(localized: "Optional")
                        Group {
                            if McpCatalog.isAddress(key) {
                                TextField(hint, text: value).keyboardType(.URL)
                            } else {
                                SecureField(hint, text: value)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedKey, equals: key.name)
                        .disabled(!canConfigure)
                        .accessibilityLabel(Text(key.prompt))
                        .accessibilityHint(Text(hint))
                        .accessibilityIdentifier("catalog-key-\(key.name)")
                    }
                    .padding(.horizontal, dp(16))
                    .padding(.vertical, dp(12))
                }
            }
            Text("Saved in \(page.agentName)’s settings on \(HostWord.phrase), never on this \(DeviceWord.name).")
                .font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2)
                .padding(.horizontal, dp(4))
        }
    }

    @ViewBuilder private var actionCaption: some View {
        if !page.sameAgent {
            Text("The selected agent has changed. Reopen this connector to continue.")
        } else if page.parent.readOnly {
            Text("This gateway is read-only. Install from a gateway you can change.")
        } else if !page.parent.isConnected {
            Text("Waiting for your gateway…")
        } else if let error = page.parent.serversError {
            InkBotBanner(tone: .warning, title: String(localized: "Couldn’t Load Connectors"), message: error,
                     recordError: false, actionTitle: String(localized: "Try Again"),
                     onAction: { Task { await page.parent.reloadServers() } })
        } else if page.parent.servers == nil || page.parent.serversFromCache {
            Text("Checking connection…")
        } else if let error = page.error {
            Text(error).foregroundStyle(Color.inkBotRed)
                .accessibilityIdentifier("catalog-app.error")
        } else if !page.missing.isEmpty {
            Text("Fill in the required fields to continue.")
        } else if !page.installing && !page.alreadyInstalled {
            Text("Review access before connecting.")
        }
    }

    private func requestConnection() {
        guard panel == nil, canConfigure else { return }
        if let key = entry.requiredEnv.first(where: {
            $0.required && (page.values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            focusedKey = key.name
            return
        }
        focusedKey = nil
        nextStep = .discardExample
        panel = .confirm
    }

    private func continueAfterDismissal() {
        defer { nextStep = nil }
        guard let host = page.host, let navigation = host.navigationController,
              navigation.topViewController === host, !host.isMovingFromParent, !navigation.isBeingDismissed else { return }
        switch nextStep {
        case .install:
            page.install(router: router)
        case .select(let id):
            guard canSwitchAgents, id != page.profile, page.parent.pickerBots.contains(where: { $0.id == id }) else { return }
            // Every app, credential and pending prompt belongs to the original profile.
            page.values.removeAll()
            page.suggestion = nil
            page.parent.profile = id
            page.parent.showConnectedConnectors = false
            navigation.popViewController(animated: true)
        case .learnMore(let url):
            LinkOpener.open(url, from: host)
        case .discardExample:
            page.suggestion = nil
        case nil:
            break
        }
    }

    private func sheetTitle(_ panel: Panel) -> String {
        switch panel {
        case .agent: String(localized: "Current agent")
        case .permissions: String(localized: "Required permissions")
        case .signIn: signInMethod
        case .source: String(localized: "Source and details")
        case .confirm: actionTitle
        }
    }

    private func sheet(for panel: Panel) -> some View {
        VStack(alignment: .leading, spacing: dp(8)) {
            HStack(alignment: .center, spacing: dp(12)) {
                Text(sheetTitle(panel))
                    .font(Font.inkBot(.title2, weight: .semibold))
                    .foregroundStyle(Color.inkBotLabel)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { self.panel = nil } label: {
                    Image(systemName: "xmark")
                        .font(Font.inkBot(.subheadline, weight: .semibold))
                        .foregroundStyle(Color.inkBotLabel2)
                        .frame(width: dp(32), height: dp(32))
                        .background(Color.inkBotFill3, in: Circle())
                        .frame(width: dp(44), height: dp(44))
                        .contentShape(Rectangle())
                }
                .buttonStyle(InkBotPressStyle.card)
                .accessibilityLabel(Text("Close"))
                .accessibilityIdentifier("catalog-app.close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: dp(16)) {
                    if panel == .agent {
                        agentChoices
                    } else {
                        connectionIdentity
                        panelContents(panel)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(Font.inkBot(.body))
                .foregroundStyle(Color.inkBotLabel)
                .lineSpacing(dp(4))
                .padding(dp(16))
                .background(Color.inkBotGroupedCard, in: RoundedRectangle(cornerRadius: dp(20)))
                if panel == .confirm {
                    Button {
                        guard page.canInstall else { return }
                        nextStep = .install
                        self.panel = nil
                    } label: {
                        Text(entry.needsSignIn && !optionalSignIn && !runsCode ? String(localized: "Continue authorization") : actionTitle)
                    }
                    .buttonStyle(InkBotButtonStyle(.primary, size: .large, fullWidth: true))
                    .disabled(!page.canInstall)
                    .accessibilityIdentifier("catalog-app.confirm")
                    .padding(.top, dp(16))
                }
            }
        }
        .padding(.horizontal, dp(20))
        .padding(.top, dp(16))
        .padding(.bottom, dp(12))
        // The primary action underneath must not show through the authorization sheet.
        .presentationBackground(Color.inkBotGroupedPage)
        .presentationDragIndicator(.visible)
        .presentationDetents(typeSize.isAccessibilitySize || runsCode ? [.large] : [.medium, .large])
    }

    private var connectionIdentity: some View {
        HStack(spacing: dp(12)) {
            CatalogLogo(entry: entry, size: 38).accessibilityLabel(Text(entry.title))
            Image(systemName: "chevron.forward").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel3)
                .accessibilityHidden(true)
            HeadImage(raw: page.parent.botHead, profile: page.profile, size: dp(32)).accessibilityHidden(true)
            Text(page.agentName).font(Font.inkBot(.body, weight: .semibold))
        }
    }

    @ViewBuilder private func panelContents(_ panel: Panel) -> some View {
        switch panel {
        case .confirm, .permissions:
            if runsCode { installationDetails }
            Text(permissions)
            if panel == .confirm {
                if entry.needsSignIn { Text(signInSummary).foregroundStyle(Color.inkBotLabel2) }
                if let prompt = page.suggestion {
                    VStack(alignment: .leading, spacing: dp(4)) {
                        Text("Draft").font(Font.inkBot(.caption)).foregroundStyle(Color.inkBotLabel2)
                        Text(prompt).font(Font.inkBot(.subheadline))
                    }
                    .padding(dp(12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.inkBotAccentSoft, in: RoundedRectangle(cornerRadius: dp(14)))
                }
                if !page.canInstall { actionCaption.font(Font.inkBot(.footnote)).foregroundStyle(Color.inkBotLabel2) }
            }
        case .signIn:
            Text(signInSummary)
            if entry.needsSignIn { Text(permissions).foregroundStyle(Color.inkBotLabel2) }
        case .source:
            sourceDetails
        case .agent:
            EmptyView()
        }
    }

    private var agentChoices: some View {
        let choices = page.parent.pickerBots.filter { canSwitchAgents || $0.id == page.profile }
        return VStack(alignment: .leading, spacing: dp(8)) {
            ForEach(choices) { bot in
                Button {
                    if bot.id != page.profile { nextStep = .select(bot.id) }
                    panel = nil
                } label: {
                    HStack(spacing: dp(12)) {
                        HeadImage(raw: bot.head, profile: bot.id, size: dp(32)).accessibilityHidden(true)
                        Text(bot.name)
                        Spacer(minLength: 0)
                        if bot.id == page.profile {
                            Image(systemName: "checkmark").foregroundStyle(Color.inkBotTintText)
                        }
                    }
                    .frame(minHeight: dp(48))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(bot.id == page.profile ? .isSelected : [])
            }
            Text("Each agent has its own connections and permissions.")
                .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            if choices.count > 1 {
                Text("Switching agents clears this form and opens the selected agent’s directory.")
                    .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            }
        }
    }

    private var installationDetails: some View {
        VStack(alignment: .leading, spacing: dp(12)) {
            if let repo = entry.installURL { detail(String(localized: "Downloads and builds"), repo) }
            if let command = entry.command {
                detail(String(localized: "Runs on \(HostWord.phrase)"), ([command] + entry.args).joined(separator: " "))
            }
        }
    }

    @ViewBuilder private var sourceDetails: some View {
        if let url = entry.url, let host = URL(string: url)?.host {
            detail(String(localized: "Connects to"), host)
        }
        Text(entry.builtIn ? String(localized: "Official remote MCP integration hosted by the provider.") : String(localized: "Reviewed and approved by Nous for Hermes’s app catalog."))
            .font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
        if let source = URL(string: entry.source), source.scheme == "https", source.host != nil {
            Button {
                nextStep = .learnMore(source)
                panel = nil
            } label: {
                Label("Learn More", systemImage: "arrow.up.right")
            }
            .inkBotSheetActionButtonStyle()
            .accessibilityIdentifier("catalog-app.learn-more")
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: dp(4)) {
            Text(label).font(Font.inkBot(.subheadline)).foregroundStyle(Color.inkBotLabel2)
            Text(value).foregroundStyle(Color.inkBotLabel).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
